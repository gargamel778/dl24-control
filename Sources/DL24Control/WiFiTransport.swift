import DL24Core
import Foundation

/// Wi-Fi link through the ESP-12F's ESPHome web server: states from `/events`, commands as POSTs.
/// It cannot reach OCP, OPP, the time limit, standby or calibration (the load does not send them
/// to the ESP).
final class WiFiTransport: NSObject, Transport, URLSessionTaskDelegate, @unchecked Sendable {
    var onEvent: ((TransportEvent) -> Void)?
    private let host: String
    private let user: String
    private let password: String
    private var task: Task<Void, Never>?
    private var readings = Readings()
    private var settings = DeviceSettings()
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = .infinity
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    init(host: String, user: String, password: String) {
        self.host = host.trimmingCharacters(in: .whitespaces)
        self.user = user
        self.password = password
    }

    func supports(_ kind: CommandKind) -> Bool { ESPHomeProtocol.supports(kind) }

    private func emit(_ e: TransportEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(e) }
    }

    private func url(_ path: String, _ query: [(String, String)] = []) -> URL? {
        var s = "http://\(host)\(path)"
        if !query.isEmpty {
            s += "?" + query.map { k, v in
                "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v)"
            }.joined(separator: "&")
        }
        return URL(string: s)
    }

    private func authorize(_ req: inout URLRequest) {
        guard !user.isEmpty else { return }
        let token = Data("\(user):\(password)".utf8).base64EncodedString()
        req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
    }

    /// Answers a digest challenge (ESPHome's default from 2027.1); basic goes in the header.
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void)
    {
        let m = challenge.protectionSpace.authenticationMethod
        if (m == NSURLAuthenticationMethodHTTPDigest || m == NSURLAuthenticationMethodHTTPBasic),
           challenge.previousFailureCount == 0, !user.isEmpty
        {
            completionHandler(.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func start() {
        task = Task.detached { [weak self] in await self?.run() }
    }

    func stop() {
        // Cancelling the task ends the event stream; a command still in flight (the load-off on
        // quit) is allowed to finish.
        task?.cancel()
        task = nil
        session.finishTasksAndInvalidate()
    }

    private func run() async {
        guard !host.isEmpty else {
            emit(.status(connected: false, name: nil, message: "Wi-Fi: set the host in Settings"))
            return
        }
        while !Task.isCancelled {
            emit(.status(connected: false, name: nil, message: "Wi-Fi: connecting to \(host)"))
            guard let u = url("/events") else { return }
            var req = URLRequest(url: u)
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            authorize(&req)
            do {
                let (bytes, response) = try await session.bytes(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 401 {
                    emit(.status(connected: false, name: nil, message: "Wi-Fi: \(host) refused the user name or password"))
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                    continue
                }
                guard code == 200 else {
                    emit(.status(connected: false, name: nil, message: "Wi-Fi: \(host) answered HTTP \(code)"))
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    continue
                }
                emit(.status(connected: true, name: host, message: "Wi-Fi: \(host)"))
                var parser = ESPHomeProtocol.SSEParser()
                // DL24_SSE_DEBUG=N prints the first N raw lines of the event stream to stderr.
                var debugLines = Int(ProcessInfo.processInfo.environment["DL24_SSE_DEBUG"] ?? "") ?? 0
                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    if debugLines > 0 {
                        debugLines -= 1
                        FileHandle.standardError.write(Data("sse| \(line.prefix(400))\n".utf8))
                    }
                    guard let (event, data) = parser.feed(line), event == "state",
                          let (key, value) = ESPHomeProtocol.parseState(Data(data.utf8))
                    else { continue }
                    let before = settings
                    if ESPHomeProtocol.apply(key, value, to: &readings, &settings) {
                        if key.hasPrefix("sensor/") || key.hasPrefix("switch/") {
                            emit(.readings(readings))
                        }
                        if settings != before { emit(.settings(settings)) }
                    }
                }
                emit(.status(connected: false, name: nil, message: "Wi-Fi: \(host) closed the event stream"))
            } catch {
                if Task.isCancelled { break }
                emit(.status(connected: false, name: nil, message: "Wi-Fi: \(error.localizedDescription)"))
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    func send(_ command: LoadCommand) {
        guard let r = ESPHomeProtocol.request(for: command), let u = url(r.path, r.query) else { return }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = Data()
        req.setValue("0", forHTTPHeaderField: "Content-Length")
        authorize(&req)
        let t = session.dataTask(with: req) { [weak self] _, response, error in
            if let error {
                self?.emit(.error("Wi-Fi: \(error.localizedDescription)"))
            } else if let code = (response as? HTTPURLResponse)?.statusCode, code >= 300 {
                self?.emit(.error("Wi-Fi: \(r.path) answered HTTP \(code)"))
            }
        }
        t.resume()
    }
}
