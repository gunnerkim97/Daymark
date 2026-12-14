import Foundation
import DaymarkCore

enum CLI {
    static func help(_ commands: [Command]) {
        print("""
        Daymark local workspace tools

          daymarkctl <group> <action> [--field value …]
          daymarkctl <group> <action> --json -
          daymarkctl <group> <action> --help
          \(PackReader.usage)
          daymarkctl mcp [--preset NAME] [--propose | --write [--allow-models]]
                         [--tools NAMES | --exclude NAMES] [--compact] [--list-tools]

        Results are JSON. Use comma-separated lists for flags, or pass a JSON object on stdin.
        Dates and times follow this Mac. Set DAYMARK_DATABASE to select another SQLite file.
        MCP reads by default. --propose adds draft submission only.
        --write permits drafts and edits. --write --allow-models also permits model calls.

        """)
        let column = (commands.map { $0.command.count }.max() ?? 0) + 2
        for entry in commands {
            let marker: String
            switch entry.access {
            case .read: marker = ""
            case .write: marker = " [write]"
            case .proposal: marker = " [draft]"
            case .model: marker = " [model]"
            case .cliOnly: marker = " [CLI only]"
            }
            print("  \(entry.command.padding(toLength: column, withPad: " ", startingAt: 0))\(entry.summary)\(marker)")
        }
        print("""

        Examples
          daymarkctl workspace today
          daymarkctl task add --title 'Review sketches' --day tomorrow --time 09:30 --duration 45
          daymarkctl task list --status open --tag studio
          daymarkctl graph context --query 'winter campaign' --characters 2000
          daymarkctl plan preview --day tomorrow --days 3 --gap 10
          daymarkctl agent hook --provider gemini-cli --template
          daymarkctl agent begin --agent Researcher --title 'Compare the proposals'
          daymarkctl usage report --days 7
        """)
    }

    static func help(_ command: Command) {
        print("daymarkctl \(command.command)\n\(command.summary)\n")
        for field in command.fields {
            let values = field.options.isEmpty ? field.kind.rawValue : field.options.joined(separator: "|")
            print("  --\(field.name) <\(values)>\(field.required ? " (required)" : "")\n      \(field.help)")
        }
        if command.access == .model { print("  --allow-models (required)\n      Allow the selected connection to run.") }
        print("  --json -\n      Read named fields as a JSON object on stdin.")
    }

    static func run(_ args: [String]) async throws {
        let commands = Command.all
        guard let group = args.first, group != "--help", group != "-h", group != "help" else { help(commands); return }
        if args.starts(with: ["agent", "hook"]) {
            AgentHookCLI.run(Array(args.dropFirst(2)))
            return
        }
        if group == "pack-mcp" {
            if args.count == 2, args.last == "--help" {
                print(PackReader.usage)
                print("Serve one reviewed reading pack with list, search and read tools. Opens no workspace.")
                return
            }
            let reader = try PackReader(Array(args.dropFirst()))
            await Stdio.serve(MCPServer(reader: reader))
            return
        }
        if group == "mcp" {
            if args.contains("--help") {
                print("""
                daymarkctl mcp [--preset NAME] [--propose | --write [--allow-models]]
                               [--tools NAMES | --exclude NAMES] [--compact] [--list-tools]
                Serve MCP on stdio using 2026-07-28 or 2025-11-25.
                --preset planner, research, monitor, memory or all (default) narrows the available commands.
                --compact offers daymark_find and daymark_read for one focused read-only preset or --tools list.
                Both share the selected permissions. For per-tool client approval, omit --compact.
                --list-tools prints JSON, then exits without opening the database.
                --tools includes only the comma-separated names from that list.
                --exclude removes the named tools instead. Omit both flags to use the preset as listed.
                Example: daymarkctl mcp --preset planner --tools daymark_plan_day,daymark_task_list
                By default clients can read workspace records. Only connect trusted clients.
                --propose permits draft submission. Only the Mac app can approve a proposal.
                --write permits drafts, edits and external progress reports.
                --write --allow-models permits calls to saved connections, which may incur costs.
                """)
                return
            }
            let selection = try MCPOptions(args.dropFirst(), commands: commands)
            if selection.listOnly {
                var inventory = try Wire.object(selection.catalog)
                if selection.compact {
                    inventory["compact"] = true
                    inventory["advertised"] = CompactReads.names
                }
                try Wire.send(inventory)
                return
            }
            let api = try DaymarkAPI(db: Database(), allowModels: selection.catalog.grant == .models)
            await Stdio.serve(MCPServer(api: api, selection: selection))
            return
        }
        let section = commands.filter { $0.command.hasPrefix(group + " ") }
        guard !section.isEmpty else { throw DaymarkError("Unknown command. Run daymarkctl --help.") }
        guard args.count >= 2, args[1] != "--help" else { help(section); return }
        guard let command = section.first(where: { $0.command == group + " " + args[1] }) else {
            throw DaymarkError("Unknown action. Run daymarkctl \(group) --help.")
        }
        if args.dropFirst(2).first == "--help" { help(command); return }
        var raw: Object = [:]
        var models = false
        var usedJSON = false
        var remaining = args.dropFirst(2)
        while let flag = remaining.popFirst() {
            if flag == "--allow-models" { models = true; continue }
            guard flag.hasPrefix("--"), let text = remaining.popFirst() else {
                throw DaymarkError("Supply a value for each named field. Run daymarkctl \(command.command) --help.")
            }
            if flag == "--json" {
                guard !usedJSON, raw.isEmpty, text == "-" else {
                    throw DaymarkError("Use --json - without other field flags and pipe in a JSON object.")
                }
                let bytes = try FileHandle.standardInput.read(upToCount: Stdio.maxFrame + 1) ?? Data()
                var data = bytes
                // A pipe can return only part of an object on each read.
                while data.count <= Stdio.maxFrame,
                      let chunk = try FileHandle.standardInput.read(upToCount: Stdio.maxFrame + 1 - data.count), !chunk.isEmpty {
                    data.append(chunk)
                }
                guard data.count <= Stdio.maxFrame, let object = try JSONSerialization.jsonObject(with: data) as? Object else {
                    throw DaymarkError("Expected one JSON object of at most 2 MiB.")
                }
                raw = object
                usedJSON = true
                continue
            }
            let key = String(flag.dropFirst(2))
            guard !usedJSON, raw[key] == nil, let field = command.fields.first(where: { $0.name == key }) else {
                throw DaymarkError("Unknown, repeated or mixed flag \(flag). Run daymarkctl \(command.command) --help.")
            }
            raw[key] = try field.parse(text)
        }
        let input = try command.validate(raw)
        let api = try DaymarkAPI(db: Database(), allowModels: models)
        try await Wire.send(api.perform(command, input))
    }
}

do {
    try await CLI.run(Array(CommandLine.arguments.dropFirst()))
} catch {
    try? Wire.send(["error": error.localizedDescription], to: .standardError)
    exit(1)
}
