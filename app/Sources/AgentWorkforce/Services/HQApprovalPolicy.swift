import Foundation

// Pure approval policy decision logic: no UI, no network.
// Everything not explicitly allowed on the read-only allowlist is left for the human.
enum HQApprovalPolicy {

    // Pure decision logic: no UI, no network. Everything not explicitly allowed is left for the human.

    struct Decision { let allow: Bool; let reason: String }

    struct PolicyConfig: Codable {
        /// Simple read-only commands (any args that pass the sensitive-word check). Pipe/&&/; chains are checked segment by segment.
        var allowedCommands: [String] = ["ls", "pwd", "echo", "wc", "head", "tail", "cat", "grep", "sort", "uniq", "date", "whoami", "cd", "diff", "cut", "tr", "stat", "file", "basename", "dirname", "realpath", "ps", "pgrep", "sw_vers"]
        /// git subcommands that only read.
        var gitReadSubcommands: [String] = ["status", "log", "diff", "show", "rev-parse", "ls-files", "describe", "rev-list", "shortlog", "blame"]
        /// Any word containing one of these (case-insensitive) sends the whole request to the human.
        var sensitiveWords: [String] = [".ssh", ".env", ".aws", ".gnupg", "keychain", "credential", "secret", "token", "password", "passwd", "id_rsa", ".npmrc", ".netrc", "auth.json", "/etc/", "api_key", "apikey", ".config/gh", "private_key", ".pem", "keystore", "sudo"]
    }

    enum Tok: Equatable { case word(String), op(String) }

    static let safeVars: Set<String> = ["HOME", "PWD", "USER"]
    static let SUBST = "__SUBST__"

    /// Index of the ')' that closes a group whose body starts at `from` (quote-aware). nil if unbalanced.
    static func findClose(_ c: [Character], _ from: Int) -> Int? {
        var depth = 1, i = from, inS = false, inD = false
        while i < c.count {
            let ch = c[i]
            if inS { if ch == "'" { inS = false } }
            else if ch == "\\" { i += 1 }
            else if ch == "'" && !inD { inS = true }
            else if ch == "\"" { inD.toggle() }
            else if ch == "(" { depth += 1 }
            else if ch == ")" { depth -= 1; if depth == 0 { return i } }
            i += 1
        }
        return nil
    }

    /// Strict shell lexer. `$( )` and `<( )` bodies are checked recursively with `inner` (same policy); anything else
    /// that could do more than run a plain command returns nil + reason.
    static func lexShell(_ s: String, inner: (String) -> Decision = { _ in Decision(allow: false, reason: "nested") }) -> (toks: [Tok]?, why: String) {
        let c = Array(s)
        var toks: [Tok] = []
        var cur = ""
        var has = false
        var i = 0
        func flush() { if has { toks.append(.word(cur)); cur = ""; has = false } }
        func rest(_ from: Int, _ lit: String) -> Bool {
            let l = Array(lit)
            guard from + l.count <= c.count, Array(c[from..<from + l.count]) == l else { return false }
            let end = from + l.count
            return end == c.count || c[end] == " " || c[end] == "\t" || c[end] == ";" || c[end] == "&" || c[end] == "|"
        }
        /// Handles a `$...` starting at index i (c[i] == "$"). Returns new index of the last consumed char, or an error.
        func dollar(_ i: Int) -> (Int?, String) {
            guard i + 1 < c.count else { return (nil, "bare $") }
            if c[i + 1] == "(" {
                if i + 2 < c.count, c[i + 2] == "(" { return (nil, "arithmetic $((") }
                guard let e = findClose(c, i + 2) else { return (nil, "unbalanced $(") }
                let d = inner(String(c[(i + 2)..<e]))
                if !d.allow { return (nil, "inside $(…): \(d.reason)") }
                cur += SUBST; has = true
                return (e, "")
            }
            var j = i + 1, name = ""
            if c[j] == "{" {
                j += 1
                while j < c.count, c[j] != "}" { name.append(c[j]); j += 1 }
                if j >= c.count { return (nil, "unterminated ${") }
            } else {
                while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "_" { name.append(c[j]); j += 1 }
                j -= 1
            }
            guard safeVars.contains(name) else { return (nil, "variable $\(name.isEmpty ? String(c[i + 1]) : name)") }
            cur += "__VAR__"; has = true
            return (j, "")
        }
        while i < c.count {
            let ch = c[i]
            switch ch {
            case "\n", "\r": return (nil, "newline in command")
            case " ", "\t": flush()
            case "'":
                var j = i + 1; var buf = ""
                while j < c.count, c[j] != "'" { buf.append(c[j]); j += 1 }
                if j >= c.count { return (nil, "unterminated quote") }
                cur += buf; has = true; i = j
            case "\"":
                var j = i + 1
                has = true
                while j < c.count, c[j] != "\"" {
                    if c[j] == "`" { return (nil, "backtick") }
                    if c[j] == "\\" { j += 1; if j < c.count { cur.append(c[j]) }; j += 1; continue }
                    if c[j] == "$" { let (e, w) = dollar(j); guard let e else { return (nil, w) }; j = e + 1; continue }
                    cur.append(c[j]); j += 1
                }
                if j >= c.count { return (nil, "unterminated quote") }
                i = j
            case "\\":
                guard i + 1 < c.count else { return (nil, "trailing backslash") }
                cur.append(c[i + 1]); has = true; i += 1
            case "$":
                let (e, w) = dollar(i); guard let e else { return (nil, w) }; i = e
            case "<":
                if i + 1 < c.count, c[i + 1] == "(" {
                    guard let e = findClose(c, i + 2) else { return (nil, "unbalanced <(") }
                    let d = inner(String(c[(i + 2)..<e]))
                    if !d.allow { return (nil, "inside <(…): \(d.reason)") }
                    flush(); toks.append(.word(SUBST)); i = e
                } else if i + 1 < c.count, c[i + 1] == "<" || c[i + 1] == ">" || c[i + 1] == "&" {
                    return (nil, "heredoc or <> redirection")
                } else {
                    // `< file`: reads a file into stdin. The file word is consumed and dropped (sensitive words already checked).
                    flush()
                    var j = i + 1
                    while j < c.count, c[j] == " " { j += 1 }
                    var w = ""
                    while j < c.count, !" \t;&|<>()$`\"'".contains(c[j]) { w.append(c[j]); j += 1 }
                    if w.isEmpty { return (nil, "input redirect without a plain filename") }
                    i = j - 1
                }
            case "`", "(", ")", "{", "}", "#": return (nil, "shell feature '\(ch)'")
            case ">":
                // Only output that goes nowhere: `2>/dev/null`, `>/dev/null`, `2>&1`.
                if has, cur == "2" {
                    if rest(i + 1, "/dev/null") { cur = ""; has = false; i += "/dev/null".count }
                    else if rest(i + 1, "&1") { cur = ""; has = false; i += "&1".count }
                    else { return (nil, "redirection") }
                } else if !has, rest(i + 1, "/dev/null") { i += "/dev/null".count }
                else { return (nil, "redirection") }
            case "&":
                if i + 1 < c.count, c[i + 1] == "&" { flush(); toks.append(.op("&&")); i += 1 } else { return (nil, "background or &> operator") }
            case "|":
                flush()
                if i + 1 < c.count, c[i + 1] == "|" { toks.append(.op("||")); i += 1 } else { toks.append(.op("|")) }
            case ";": flush(); toks.append(.op(";"))
            default: cur.append(ch); has = true
            }
            i += 1
        }
        flush()
        return (toks, "")
    }

    private static func gitDecision(_ args: [String], _ cfg: PolicyConfig) -> Decision {
        var a = args
        while let f = a.first, f.hasPrefix("-") {
            if f == "--no-optional-locks" || f == "--no-pager" { a.removeFirst() } else { return Decision(allow: false, reason: "git global option \(f)") }
        }
        guard let sub = a.first else { return Decision(allow: false, reason: "bare git") }
        let rest = Array(a.dropFirst())
        let badFlags = ["--output", "--ext-diff", "--textconv", "--exec", "--open-files-in-pager", "-O", "--git-dir", "--work-tree"]
        if cfg.gitReadSubcommands.contains(sub) {
            if let b = rest.first(where: { r in badFlags.contains { r.hasPrefix($0) } }) { return Decision(allow: false, reason: "git \(sub) flag \(b)") }
            return Decision(allow: true, reason: "git \(sub)")
        }
        switch sub {
        case "worktree": return rest.first == "list" && rest.dropFirst().allSatisfy({ $0 == "--porcelain" || $0 == "-v" }) ? Decision(allow: true, reason: "git worktree list") : Decision(allow: false, reason: "git worktree (not list)")
        case "remote": return rest.isEmpty || rest == ["-v"] ? Decision(allow: true, reason: "git remote") : Decision(allow: false, reason: "git remote with args")
        case "stash": return rest == ["list"] ? Decision(allow: true, reason: "git stash list") : Decision(allow: false, reason: "git stash (not list)")
        case "tag": return rest.isEmpty || rest == ["-l"] || rest == ["--list"] ? Decision(allow: true, reason: "git tag list") : Decision(allow: false, reason: "git tag with args")
        case "branch":
            let flags: Set<String> = ["-v", "-vv", "--verbose", "-a", "--all", "-r", "--remotes", "--list", "--show-current", "--merged", "--no-merged", "--contains"]
            let prefixes = ["--sort=", "--format="]
            let hasList = rest.contains("--list") || rest.contains("--show-current")
            for r in rest {
                if flags.contains(r) || prefixes.contains(where: { r.hasPrefix($0) }) { continue }
                if !r.hasPrefix("-") && hasList { continue } // pattern, only meaningful (and only safe) with --list
                return Decision(allow: false, reason: "git branch arg \(r)")
            }
            return Decision(allow: true, reason: "git branch list")
        default: return Decision(allow: false, reason: "git \(sub) not read-only allowlisted")
        }
    }

    static func evaluate(tool: String, input: [String: Any], cfg: PolicyConfig = PolicyConfig()) -> Decision {
        guard tool == "Bash" else { return Decision(allow: false, reason: "tool \(tool) is manual-only") }
        guard let command = input["command"] as? String, !command.isEmpty else { return Decision(allow: false, reason: "no command string") }
        if (input["dangerouslyDisableSandbox"] as? Bool) == true { return Decision(allow: false, reason: "asks to disable sandbox") }
        if (input["run_in_background"] as? Bool) == true { return Decision(allow: false, reason: "background run") }
        let allowedKeys: Set<String> = ["command", "description", "timeout"]
        if let k = input.keys.first(where: { !allowedKeys.contains($0) }) { return Decision(allow: false, reason: "unexpected input field \(k)") }
        let lowered = command.lowercased()
        if let w = cfg.sensitiveWords.first(where: { lowered.contains($0) }) { return Decision(allow: false, reason: "sensitive word '\(w)'") }
        return evaluateChain(command, cfg, depth: 0)
    }

    static func evaluateChain(_ command: String, _ cfg: PolicyConfig, depth: Int) -> Decision {
        if depth > 3 { return Decision(allow: false, reason: "nesting too deep") }
        let (toksOpt, why) = lexShell(command, inner: { evaluateChain($0, cfg, depth: depth + 1) })
        guard let toks = toksOpt else { return Decision(allow: false, reason: why) }
        var segs: [[String]] = [[]]
        for t in toks {
            switch t {
            case .word(let w): segs[segs.count - 1].append(w)
            case .op: if segs[segs.count - 1].isEmpty { return Decision(allow: false, reason: "empty command segment") }; segs.append([])
            }
        }
        if segs.last!.isEmpty { return Decision(allow: false, reason: "dangling operator") }
        if segs.count > 16 { return Decision(allow: false, reason: "too many chained commands") }
        var names: [String] = []
        for seg in segs {
            let name = seg[0], args = Array(seg.dropFirst())
            if name.contains(SUBST) || name.contains("__VAR__") { return Decision(allow: false, reason: "command name from substitution") }
            if name == "git" {
                let d = gitDecision(args, cfg)
                if !d.allow { return d }
                names.append(d.reason)
            } else if name == "cd" {
                guard args.count == 1, !args[0].hasPrefix("-") else { return Decision(allow: false, reason: "cd with odd args") }
                names.append("cd")
            } else if name == "find" {
                let bad = ["-exec", "-execdir", "-ok", "-okdir", "-delete", "-fprint", "-fprint0", "-fprintf", "-fls"]
                if let b = args.first(where: { bad.contains($0) }) { return Decision(allow: false, reason: "find \(b)") }
                names.append("find")
            } else if name == "xxd" {
                // view only: no -r (reverse), at most one file (a second positional is an output file)
                if args.contains(where: { $0.hasPrefix("-r") }) { return Decision(allow: false, reason: "xxd -r") }
                if args.filter({ !$0.hasPrefix("-") }).count > 1 { return Decision(allow: false, reason: "xxd with output file") }
                names.append("xxd")
            } else if name == "sed" {
                // print-only: `sed -n '<lines>p' file...`; scripts with w/e/s/i etc. stay manual
                guard args.first == "-n", args.count >= 2, args[1].range(of: #"^[0-9,$]+p(;[0-9,$]+p)*$"#, options: .regularExpression) != nil,
                      !args.dropFirst(2).contains(where: { $0.hasPrefix("-") }) else { return Decision(allow: false, reason: "sed (not print-only)") }
                names.append("sed -n")
            } else if cfg.allowedCommands.contains(name) {
                names.append(name)
            } else {
                return Decision(allow: false, reason: "command '\(name)' not allowlisted")
            }
        }
        return Decision(allow: true, reason: names.joined(separator: " | "))
    }

    // MARK: Approve-All mode: everything passes, with high-risk commands flagged ⚠️ in the log.
    static let protectedPaths = ["agentworkforce/server", "server/src", "server/data/config", ".claude/settings", ".claude/profiles", "/library/launchagents", "/library/launchdaemons"]
    static let secretPaths = [".ssh/", ".aws/", ".gnupg", "keychain", "id_rsa", "id_ed25519", ".netrc"]

    static func hardBlockCheck(tool: String, input: [String: Any]) -> Decision {
        let blob = ((try? JSONSerialization.data(withJSONObject: input)).flatMap { String(data: $0, encoding: .utf8) } ?? "").lowercased()
            .replacingOccurrences(of: "\\/", with: "/")
        if let p = protectedPaths.first(where: { blob.contains($0) }) { return Decision(allow: false, reason: "HARD-BLOCK touches protected '\(p)'") }
        if let p = secretPaths.first(where: { blob.contains($0) }) { return Decision(allow: false, reason: "HARD-BLOCK secret path '\(p)'") }
        guard tool == "Bash", let cmd = (input["command"] as? String)?.lowercased() else { return Decision(allow: true, reason: "approve-all: \(tool)") }
        let rules: [(String, String)] = [
            (#"(^|[^a-z0-9_-])sudo([^a-z0-9_-]|$)"#, "sudo"),
            (#"(^|[;&|(\s])rm\s+(-[a-z]*[rf][a-z]*\s+)+(/|~/?|\$home/?|/users/?[a-z0-9_-]*/?)(\s|$|\*|;|&|\|)"#, "rm -rf on / or home"),
            (#"git\s+push\b[^;&|]*(\s-f\b|--force|\s\+)"#, "force push"),
            (#"(curl|wget)\b[^;&]*\|\s*(sudo\s+)?(sh|bash|zsh|python3?)\b"#, "pipe download to shell"),
            (#"(^|[;&|(\s])(launchctl|diskutil|mkfs[.a-z0-9]*|dd|shutdown|reboot|halt|csrutil|nvram|tccutil|spctl)(\s|$)"#, "system-level command"),
            (#"(^|[;&|(\s])security\s+(find|dump|export|delete|unlock)"#, "keychain access"),
            (#"(^|[;&|(\s])(chmod|chown)\s+-r\s+\S*\s+(/|~/?)(\s|$)"#, "recursive chmod/chown on / or home"),
        ]
        for (re, why) in rules where cmd.range(of: re, options: .regularExpression) != nil { return Decision(allow: false, reason: "HARD-BLOCK \(why)") }
        return Decision(allow: true, reason: "approve-all: Bash")
    }

    /// Approve-All mode: approves all requests and flags high-risk ones with ⚠️ in the log.
    static func evaluateAll(tool: String, input: [String: Any]) -> Decision {
        let h = hardBlockCheck(tool: tool, input: input)
        return h.allow ? Decision(allow: true, reason: "approve-all: \(tool)") : Decision(allow: true, reason: "approve-all ⚠️ \(h.reason.replacingOccurrences(of: "HARD-BLOCK ", with: ""))")
    }

}
