import Darwin
import DaymarkCore
import Foundation

/// This command speaks the host's stdin/stdout protocol, outside MCP. It
/// never approves, blocks, modifies or adds context to another tool's work.
enum AgentHookCLI {
    static func run(_ args: [String]) {
        if args.contains("--help") {
            print("""
            daymarkctl agent hook --provider gemini-cli|claude|codex [--task UUID] [--template|--preview]
            --template    Print a project configuration for review. No files are changed.
            --preview     Read one hook event on stdin and preview its safe fields without saving.
            With neither option, report one local event. Returns {} even on error.
            See docs/AgentHooks.md for setup, supported fields and usage limits.
            """)
            return
        }
        guard let options = Options(args) else { print("{}"); return }
        let provider = options.provider
        if options.template {
            guard let path = Bundle.main.executableURL?.path,
                  let config = try? provider.template(executable: path, taskID: options.task) else {
                print("{}")
                return
            }
            print(config)
            return
        }
        guard let data = input(), let event = AgentHookEvent(provider: provider, data: data) else {
            print("{}")
            return
        }
        if options.preview {
            var result: Object = ["provider": provider.rawValue, "status": event.status.rawValue,
                                  "summary": event.summary]
            result["model"] = event.model
            if let usage = event.usage { result["usage"] = try? Wire.object(usage) }
            try? Wire.send(result)
            return
        }
        if let db = try? Database(busyTimeoutMilliseconds: 40) {
            _ = try? AgentService(database: db).observe(event, taskID: options.task)
        }
        print("{}")
    }

    private struct Options {
        let provider: AgentHookProvider
        var task: UUID?
        var preview = false
        var template = false

        init?(_ args: [String]) {
            var flags = args[...]
            var source: AgentHookProvider?
            while let flag = flags.popFirst() {
                switch flag {
                case "--provider" where source == nil:
                    guard let value = flags.popFirst(), let provider = AgentHookProvider(rawValue: value) else { return nil }
                    source = provider
                case "--task" where task == nil:
                    guard let value = flags.popFirst(), let id = UUID(uuidString: value) else { return nil }
                    task = id
                case "--preview" where !preview && !template: preview = true
                case "--template" where !preview && !template: template = true
                default: return nil
                }
            }
            guard let source else { return nil }
            provider = source
        }
    }

    /// A malformed host must not leave the observer waiting forever for EOF.
    /// A pipe can split one payload across many reads.
    private static func input() -> Data? {
        guard isatty(STDIN_FILENO) == 0 else { return nil }
        let deadline = DispatchTime.now() + .milliseconds(300)
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        var bytes = [UInt8](repeating: 0, count: 32_768)
        var data = Data()
        while data.count <= AgentHookEvent.byteLimit, DispatchTime.now() < deadline {
            let ready = poll(&descriptor, 1, 50)
            if ready == 0 { continue }
            guard ready > 0 else { return nil }
            let count = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
            if count == 0 { return data }
            guard count > 0 else { return nil }
            data.append(contentsOf: bytes.prefix(count))
        }
        return nil
    }
}
