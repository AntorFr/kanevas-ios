import CryptoKit
import Foundation
@testable import KanevasCore

/// A double of the session door of Kanevas, in memory: one account, one session, its package, its lease, and the entries it was sent. It
/// answers as `baux.ts` and `remontee.ts` of the site do, for what the app reads. A fault is laid on one request.
final class FakeKanevas {
    enum Fault {
        /// The request never reaches the server.
        case unreachable
        /// The server does what is asked and its answer is lost.
        case answerLost
        case status(Int, String)
    }

    struct Request {
        let line: String
        let cookies: String?
        let authorization: String?
        let body: [String: Any]
    }

    let site = URL(string: "https://kanevas.example")!
    /// The session of the site, as its cookie holds it.
    let secret = "un-secret-bien-garde"
    /// The account signed in is the game master of the universe, or one of its players.
    var role = "mj"
    var isDown = false
    /// Laid on the next request whose line contains the text.
    var faults: [(on: String, Fault)] = []
    /// Called at each request, before it is answered.
    var watch: ((String) -> Void)?

    private(set) var requests: [Request] = []
    /// What the package holds, changed by the tests; its print follows.
    var content = "a"
    var media: [Data] = []
    var goneMedia: Set<String> = []
    private(set) var lease: [String: Any]?
    private(set) var pens = 0
    private(set) var leasedOn: String?
    /// The entries filed under the last lease, by number.
    var filed: [Int: String] = [:]
    private(set) var states: [String: String]?
    var leaseIsActive: Bool { lease?["statut"] as? String == "actif" }

    var fingerprint: String { String(Self.print(Data(content.utf8)).prefix(32)) }

    static func print(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    var package: [String: Any] {
        ["version_format": 1, "version_kanevas": "0.80.0", "empreinte": fingerprint, "contenu": content,
         "seance": ["cle": "le-phare-1", "titre": "Le phare"], "manques": [],
         "medias": media.map { ["sha256": Self.print($0), "taille": $0.count, "type": "image/webp", "extension": "webp",
                                "adresse": "/api/v1/univers/7/fichiers/\(Self.print($0).prefix(6))/contenu"] }]
    }

    /// Another device, or the site, takes the pen or gives it back.
    func take(by device: String) { lay(device, on: fingerprint) }
    func breakLease() { lease?["statut"] = "rompu" }

    private func lay(_ device: String, on print: String) {
        pens += 1
        filed = [:]
        leasedOn = print
        lease = ["bail": "b\(pens)", "appareil": device, "statut": "actif", "depuis_rang": 2, "dernier_n": 0,
                 "pris_le": "2027-03-06T21:32:40.000Z", "rendu_le": NSNull()]
    }

    // MARK: The door

    func session() -> URLSession {
        Wire.server = self
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Wire.self]
        return URLSession(configuration: configuration)
    }

    fileprivate func answer(_ request: URLRequest, body: Data) -> Result<(Int, Data), URLError> {
        let path = request.url!.path + (request.url!.query.map { "?" + $0 } ?? "")
        let line = "\(request.httpMethod ?? "?") \(path)"
        watch?(line)
        if isDown { return .failure(URLError(.cannotConnectToHost)) }
        if path == "/healthz" { return .success((200, Data("{\"ok\":true}".utf8))) }
        requests.append(Request(line: line, cookies: request.value(forHTTPHeaderField: "Cookie"), authorization: request.value(forHTTPHeaderField: "Authorization"),
                                body: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]))
        let fault = faults.firstIndex { line.contains($0.on) }.map { faults.remove(at: $0).1 }
        switch fault {
        case .unreachable?: return .failure(URLError(.cannotConnectToHost))
        case .status(let status, let code)?: return .success((status, json(["message": "Non.", "code": code])))
        case .answerLost?:
            _ = serve(line, requests.last!.body)
            return .failure(URLError(.networkConnectionLost))
        case nil:
            guard requests.last?.cookies == "kanevas_session=\(secret)" else { return .success((401, json(["message": "Non connecté"]))) }
            let (status, data) = serve(line, requests.last!.body)
            return .success((status, data))
        }
    }

    private func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }

    private func serve(_ line: String, _ body: [String: Any]) -> (Int, Data) {
        let root = "/api/univers/7/outils/table/seance/seances"
        switch line {
        case "GET /api/univers/7", "GET /api/univers/les-confins":
            return (200, json(["id": 7, "cle": "les-confins", "nom": "Les confins", "role": role]))
        case "GET \(root)", "GET \(root)?curseur=suite": return (200, json(["seances": [], "curseur": NSNull()]))
        case "GET \(root)/le-phare-1": return (200, json(["cle": "le-phare-1", "bail": (leaseIsActive ? lease! as Any : NSNull())]))
        case "GET \(root)/le-phare-1/paquet": return (200, json(package))
        case "POST \(root)/le-phare-1/bail":
            if leaseIsActive { return (423, json(["code": "seance_emportee"])) }
            if body["empreinte"] as? String != fingerprint { return (409, json(["code": "paquet_perime"])) }
            lay(body["appareil"] as? String ?? "", on: fingerprint)
            return (200, json(lease!))
        case "PUT \(root)/le-phare-1/remontee": return (200, json(upload(body)))
        case let line where line.hasPrefix("GET /api/univers/7/fichiers/"):
            let found = media.first { line.contains(Self.print($0).prefix(6)) && !goneMedia.contains(Self.print($0)) }
            return found.map { (200, $0) } ?? (404, json(["code": "introuvable"]))
        default: return (404, json(["code": "introuvable"]))
        }
    }

    private func upload(_ body: [String: Any]) -> [String: Any] {
        let entries = body["entrees"] as? [[String: Any]] ?? []
        var last = filed.keys.max() ?? 0, known = 0, gap = false
        for entry in entries {
            let n = entry["n"] as! Int, text = entry["entree"] as! String
            if filed[n] == text { known += 1; continue }
            guard n == last + 1 else { gap = true; break }
            filed[n] = text
            last = n
        }
        if let sent = body["etats"] as? [String: String] { states = sent }
        if body["fin"] as? Bool == true, !gap, leaseIsActive { lease?["statut"] = "rendu" }
        return ["bail": body["bail"] as? String ?? "", "rangees_en": body["empreinte_paquet"] as? String == leasedOn ? "seance" : "orphelin",
                "recues": entries.count, "inchangees": known, "non_pliees": 0, "dernier_n": last, "avertissements": []]
    }
}

/// Hands the requests of a session to the double.
private final class Wire: URLProtocol {
    static weak var server: FakeKanevas?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
        }
        // One at a time, on the main thread, where the tests read and change the double.
        DispatchQueue.main.async { [self] in
            guard let server = Self.server else { return client?.urlProtocol(self, didFailWithError: URLError(.unknown)) ?? () }
            switch server.answer(request, body: body) {
            case .failure(let error): client?.urlProtocol(self, didFailWithError: error)
            case .success(let (status, data)):
                let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Length": String(data.count)])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
}
