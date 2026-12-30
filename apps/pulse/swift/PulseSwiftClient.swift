import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func httpRequest(_ req: URLRequest) async throws -> (Data, URLResponse) {
    #if canImport(FoundationNetworking)
    return try await withCheckedThrowingContinuation { cont in
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err {
                cont.resume(throwing: err)
            } else if let data, let resp {
                cont.resume(returning: (data, resp))
            } else {
                cont.resume(throwing: URLError(.badServerResponse))
            }
        }.resume()
    }
    #else
    return try await URLSession.shared.data(for: req)
    #endif
}

@main
struct PulseSwiftClient {
    static func main() async throws {
        // 1. Verify native Blood arm64 ABI
        try PulsePlasma.verifyABI()

        let baseURL = ProcessInfo.processInfo.environment["PULSE_URL"] ?? "http://127.0.0.1:8787"
        let title = "Render SwiftUI @Observable feed"
        let urgency: UInt32 = 9
        let impact: UInt32 = 9

        // 2. Execute shared Blood logic locally via native arm64 FFI (Tier 0, Tier 1, Tier 2)
        let localScore = priorityScore(urgency: urgency, impact: impact)
        let localBadge = try formatBadge(title: title, urgency: urgency, impact: impact)
        precondition(localScore == 90)
        precondition(localBadge == "[P0:90] Render SwiftUI @Observable feed")

        // Verify Swift 6 typed `throws(PulseError)`
        var caughtEmpty = false
        do {
            _ = try formatBadge(title: "   ", urgency: 5, impact: 5)
        } catch let err {
            if err == .emptyTitle { caughtEmpty = true }
        }
        precondition(caughtEmpty, "Expected typed PulseError.emptyTitle")

        // Tier 1 zero-copy `[MetricSample]` slice into Blood arm64
        let samples = [
            MetricSample(tsMs: 1, latencyUs: 60.0, load: 1.0),
            MetricSample(tsMs: 2, latencyUs: 100.0, load: 3.0),
        ]
        precondition(summarizeSamples(samples: samples) == 90.0)

        // 3. Exercise SwiftUI `@Observable @MainActor PulseBoardStore` locally
        #if canImport(Observation)
        if #available(macOS 14.0, *) {
            await MainActor.run {
                let localBoard = PulseBoard(name: "SwiftUI Preview")
                let store = PulseBoardStore(core: localBoard)
                let added = try! store.addTask(title: title, urgency: urgency, impact: impact)
                precondition(added.priority == localScore)
                precondition(store.state.tasks.count == 1)
                precondition(store.revision == 1)
                localBoard.close()
            }
        }
        #endif

        // 4. Dispatch live to the Node.js Blood WASM server and verify cross-runtime parity!
        var req = URLRequest(url: URL(string: "\(baseURL)/api/tasks")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "title": title,
            "urgency": Int(urgency),
            "impact": Int(impact),
        ])
        let (data, resp) = try await httpRequest(req)
        let httpResp = resp as! HTTPURLResponse
        precondition(httpResp.statusCode == 201, "Expected 201 from Node WASM server, got \(httpResp.statusCode)")

        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let serverPriority = UInt32(json["priority"] as! Int)
        let serverBadge = json["badge"] as! String
        precondition(serverPriority == localScore, "Swift native Blood != Node WASM Blood priority")
        precondition(serverBadge == localBadge, "Swift native Blood != Node WASM Blood badge")

        print("[swift-client] ABI 0x\(String(PulsePlasma.expectedAbiHash, radix: 16)) | local Blood == Node WASM -> \(serverBadge) (id=\(json["id"]!))")
    }
}
