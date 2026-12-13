import DL24Core
import Foundation

enum TransportEvent {
    /// connected: talking to the load; name: what it calls itself; message: for the status line.
    case status(connected: Bool, name: String?, message: String)
    case readings(Readings)
    case settings(DeviceSettings)
    case error(String)
}

/// A link to the load. Events are delivered on the main queue.
protocol Transport: AnyObject {
    var onEvent: ((TransportEvent) -> Void)? { get set }
    func start()
    func stop()
    func send(_ command: LoadCommand)
    func supports(_ kind: CommandKind) -> Bool
}
