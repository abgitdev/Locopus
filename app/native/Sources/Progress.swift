import Foundation

struct InstallerEvent: Codable, Equatable {
    enum Operation: String, Codable { case install, uninstall }
    enum State: String, Codable { case started, completed, skipped, failed, finished }
    let version: Int
    let operation: Operation
    let step: Int
    let total: Int
    let phase: String
    let state: State
    let key: String
    let params: [String: String]
    let errorCode: String?
}

struct ProgressStream {
    enum Failure: Error { case invalidEvent, outOfOrder, incomplete }
    let operation: InstallerEvent.Operation
    private(set) var last: InstallerEvent?
    private(set) var phases = [String: InstallerEvent]()

    init(_ operation: InstallerEvent.Operation) { self.operation = operation }

    @discardableResult
    mutating func receive(_ line: Data) throws -> InstallerEvent {
        let event = try JSONDecoder().decode(InstallerEvent.self, from: line)
        guard event.version == 1, event.operation == operation,
              event.step > 0, event.step <= event.total,
              !event.key.isEmpty, !event.phase.isEmpty,
              (event.state == .failed ? event.errorCode?.isEmpty == false : event.errorCode == nil),
              event.state != .finished || event.step == event.total else {
            throw Failure.invalidEvent
        }
        if let last {
            guard last.state != .failed, last.state != .finished,
                  last.total == event.total, last.step <= event.step else {
                throw Failure.outOfOrder
            }
        }
        last = event
        phases[event.phase] = event
        return event
    }

    func verifyExit(_ status: Int32) throws {
        guard status == 0, last?.state == .finished else { throw Failure.incomplete }
    }
}
