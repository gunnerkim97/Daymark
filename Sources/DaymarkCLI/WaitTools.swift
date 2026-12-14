import Foundation
import DaymarkCore

extension Command {
    static let waitTools: [Command] = {
        let access = [
            Field("board", "Board UUID from a one-use report invitation.", required: true),
            Field("delivery", "Delivery UUID from that invitation.", required: true),
            Field("ticket", "One-use report ticket UUID. Keep private.", required: true)
        ]
        return [
            Command("waits status", "Check one invited delivery. No names, other deliveries, requests or replies.", .read, access),
            Command("waits report", "Submit one waiting or delivered signal for desktop review. Consumes one ticket. Does not accept any work.", .write, access + [
                Field("revision", "Current revision UUID returned by waits status.", required: true),
                Field("state", "Your own delivery signal.", required: true, options: ["waiting", "delivered"])
            ])
        ]
    }()
}

extension DaymarkAPI {
    func waits(_ command: String, _ input: Parameters) throws -> Object {
        let service = WaitService(db)
        let board = try input.id("board"), delivery = try input.id("delivery"), ticket = try input.id("ticket")
        if command == "waits status" {
            return try Wire.object(service.status(board: board, delivery: delivery, ticket: ticket))
        }
        guard command == "waits report", let signal = WaitSignal(rawValue: input.string("state")) else {
            throw DaymarkError("Choose waiting or delivered.")
        }
        try service.report(board: board, delivery: delivery, ticket: ticket,
                           revision: input.id("revision"), signal: signal)
        return ["pendingReview": true]
    }
}
