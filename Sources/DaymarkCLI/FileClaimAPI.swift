import Foundation
import DaymarkCore

extension Command {
    static let fileClaims: [Command] = {
        let scope = [
            Field("board", "Repository UUID displayed when granting tool access.", required: true),
            Field("run", "Authorized external run UUID.", required: true)
        ]
        let edit = scope + [Field("revision", "Current worker revision from claim status.", required: true)]
        return [
            Command("claim counts", "Aggregate file claim counts from explicitly shared repositories. No names, IDs or paths.", .read),
            Command("claim status", "Read your plan and revision. Requires a desktop-issued DAYMARK_CLAIM_PASS.", .cliOnly, scope),
            Command("claim submit", "Replace your full plan if free. A conflict saves the request without changing current holdings.",
                    .cliOnly, edit + [
                        Field("purpose", "Brief intended change, visible to the desktop.", required: true),
                        Field("paths", "Exact relative paths, one per line. Commas are literal. No wildcards.", required: true)
                    ]),
            Command("claim retry", "Retry your entire pending plan. Check held before editing anything.", .cliOnly, edit),
            Command("claim withdraw", "Withdraw your waiting request and keep held files.", .cliOnly, edit),
            Command("claim release", "Clear your held files and waiting request. Keep tool access.", .cliOnly, edit)
        ]
    }()
}

extension DaymarkAPI {
    func fileClaims(_ command: String, _ p: Parameters) throws -> Object {
        let service = FileClaimService(database: db)
        let request: FileClaimRequest?
        switch command {
        case "claim counts": return try Wire.object(service.sharedCounts())
        case "claim status": request = nil
        case "claim submit": request = .submit(purpose: p.string("purpose"), paths: FileClaimPlan.lines(p.string("paths")))
        case "claim retry": request = .retry
        case "claim withdraw": request = .withdraw
        case "claim release": request = .release
        default: throw DaymarkError("Unknown file claim command.")
        }
        let pass = ProcessInfo.processInfo.environment["DAYMARK_CLAIM_PASS"] ?? ""
        return try Wire.object(service.client(boardID: p.id("board"), runID: p.id("run"), pass: pass,
                                              revision: p.optionalID("revision"), request: request))
    }
}
