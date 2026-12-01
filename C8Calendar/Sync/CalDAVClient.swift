import Foundation

struct RemoteCalendar: Equatable {
    var url: URL
    var name: String
    var colorHex: String?
    var ctag: String?
    var readOnly: Bool
}

enum CalDAVError: LocalizedError {
    case http(Int, String)
    case badURL
    case notCalDAV
    case unauthorized
    case conflict
    case rateLimited

    /// Shown when something answered but it isn't a calendar server (a website, a dashboard, a wrong port…).
    static let noServerHint = "No calendar server answered at this address. C8 Calendar needs a calendar server to sync with: "
        + "C8 Calendar Server (free, install it on any computer) or Nextcloud with its Calendar app (or iCloud / another CalDAV server). "
        + "Check the address and port — C8 Calendar Server uses port 5232. Setup: github.com/viv1810x/c8-calendar"

    var errorDescription: String? {
        switch self {
        case .http(let code, let url):
            if [400, 404, 405, 501].contains(code) { return CalDAVError.noServerHint }
            return "The server answered \(code) for \(url)."
        case .badURL: return "That server address doesn't look right."
        case .notCalDAV: return CalDAVError.noServerHint
        case .unauthorized: return "The username or password was rejected. Nextcloud with two-step login needs an app password (Nextcloud → Settings → Security); iCloud needs an app-specific password from account.apple.com."
        case .conflict: return "The event changed on the server at the same time. The server's copy was kept."
        case .rateLimited: return "Too many wrong sign-ins from this device, so the server is pausing it. Wait 10 minutes, check the password, and try again."
        }
    }
}

/// A small CalDAV (RFC 4791) client: discovery, calendar listing, ETag diffing, multiget, PUT/DELETE, MKCALENDAR.
final class CalDAVClient: NSObject, URLSessionTaskDelegate {
    let username: String
    let password: String
    let allowSelfSigned: Bool
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.httpCookieStorage = HTTPCookieStorage()
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    init(username: String, password: String, allowSelfSigned: Bool = false) {
        self.username = username; self.password = password; self.allowSelfSigned = allowSelfSigned
    }

    deinit { session.invalidateAndCancel() }

    // MARK: HTTP

    @discardableResult
    func send(_ url: URL, method: String, depth: String? = nil, body: String? = nil,
              contentType: String = "application/xml; charset=utf-8", headers: [String: String] = [:],
              accept: Set<Int> = [200, 201, 204, 207]) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let depth { req.setValue(depth, forHTTPHeaderField: "Depth") }
        if let body { req.httpBody = Data(body.utf8); req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if !username.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("C8Calendar/1.0", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CalDAVError.badURL }
        if http.statusCode == 401 || http.statusCode == 403 && method == "PROPFIND" { throw CalDAVError.unauthorized }
        if http.statusCode == 412 { throw CalDAVError.conflict }
        if http.statusCode == 429 { throw CalDAVError.rateLimited }
        guard accept.contains(http.statusCode) else { throw CalDAVError.http(http.statusCode, url.path) }
        return (data, http)
    }

    func propfind(_ url: URL, depth: String, props: String) async throws -> [DAVResponse] {
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:ic="http://apple.com/ns/ical/">
          <d:prop>\(props)</d:prop>
        </d:propfind>
        """
        let (data, _) = try await send(url, method: "PROPFIND", depth: depth, body: body)
        return DAVResponse.parseMultistatus(data)
    }

    func resolve(_ href: String, against base: URL) -> URL {
        URL(string: href, relativeTo: base)?.absoluteURL ?? base
    }

    // MARK: Discovery

    /// Finds the user's calendars starting from any URL: a server root, a .well-known path, a principal or a calendar home.
    func discover(_ start: URL) async throws -> [RemoteCalendar] {
        var candidates = [start]
        if let wk = URL(string: "/.well-known/caldav", relativeTo: start)?.absoluteURL { candidates.append(wk) }
        var lastError: Error = CalDAVError.notCalDAV
        for base in candidates {
            do {
                if let home = try await calendarHome(from: base) {
                    let cals = try await listCalendars(home: home)
                    if !cals.isEmpty { return cals }
                }
                // Maybe the URL itself is a calendar collection.
                let direct = try await listCalendars(home: base, depth: "0")
                if !direct.isEmpty { return direct }
            } catch CalDAVError.unauthorized {
                throw CalDAVError.unauthorized
            } catch { lastError = error }
        }
        throw lastError
    }

    private func calendarHome(from base: URL) async throws -> URL? {
        let r = try await propfind(base, depth: "0", props: "<d:current-user-principal/><c:calendar-home-set/>")
        if let home = r.first?.props["calendar-home-set"]?.child("href")?.trimmed {
            return resolve(home, against: base)
        }
        guard let p = r.first?.props["current-user-principal"]?.child("href")?.trimmed else { return nil }
        let principal = resolve(p, against: base)
        let r2 = try await propfind(principal, depth: "0", props: "<c:calendar-home-set/>")
        return r2.first?.props["calendar-home-set"]?.child("href").map { resolve($0.trimmed, against: principal) }
    }

    func listCalendars(home: URL, depth: String = "1") async throws -> [RemoteCalendar] {
        let r = try await propfind(home, depth: depth, props: """
            <d:resourcetype/><d:displayname/><cs:getctag/><d:sync-token/><ic:calendar-color/>
            <c:supported-calendar-component-set/><d:current-user-privilege-set/>
            """)
        return r.compactMap { resp in
            guard let type = resp.props["resourcetype"], type.child("calendar") != nil else { return nil }
            if let comps = resp.props["supported-calendar-component-set"], !comps.children.isEmpty,
               !comps.children.contains(where: { $0.attributes["name"]?.uppercased() == "VEVENT" }) {
                return nil // a task list (VTODO only), not a calendar
            }
            let url = resolve(resp.href, against: home)
            let name = resp.props["displayname"]?.trimmed
            let privs = resp.props["current-user-privilege-set"]
            let canWrite = privs == nil || privs!.children.contains { p in
                p.child("write") != nil || p.child("all") != nil || p.child("write-content") != nil || p.child("bind") != nil
            }
            var color = resp.props["calendar-color"]?.trimmed
            if let c = color, c.count == 9 { color = String(c.prefix(7)) } // #RRGGBBAA → #RRGGBB
            let tag = resp.props["getctag"]?.trimmed ?? resp.props["sync-token"]?.trimmed
            return RemoteCalendar(url: url, name: (name?.isEmpty == false ? name! : url.lastPathComponent),
                                  colorHex: color, ctag: tag, readOnly: !canWrite)
        }
    }

    func ctag(_ calendar: URL) async throws -> String? {
        let r = try await propfind(calendar, depth: "0", props: "<cs:getctag/><d:sync-token/>")
        return r.first.flatMap { $0.props["getctag"]?.trimmed ?? $0.props["sync-token"]?.trimmed }
    }

    // MARK: Events

    /// href → etag for every VEVENT resource in the calendar.
    func etags(_ calendar: URL) async throws -> [String: String] {
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/></d:prop>
          <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT"/></c:comp-filter></c:filter>
        </c:calendar-query>
        """
        var out: [String: String] = [:]
        do {
            let (data, _) = try await send(calendar, method: "REPORT", depth: "1", body: body)
            for r in DAVResponse.parseMultistatus(data) {
                guard let tag = r.props["getetag"]?.trimmed else { continue }
                out[resolve(r.href, against: calendar).absoluteString] = tag
            }
        } catch CalDAVError.http(let code, _) where code == 400 || code == 403 || code == 405 || code == 501 {
            // Fall back to a plain listing for servers without calendar-query.
            for r in try await propfind(calendar, depth: "1", props: "<d:getetag/><d:getcontenttype/>") {
                let url = resolve(r.href, against: calendar)
                guard url.absoluteString != calendar.absoluteString, let tag = r.props["getetag"]?.trimmed else { continue }
                if let type = r.props["getcontenttype"]?.trimmed, !type.contains("calendar") { continue }
                out[url.absoluteString] = tag
            }
        }
        return out
    }

    struct Resource { var url: URL; var etag: String?; var ics: String }

    func multiget(_ calendar: URL, urls: [URL]) async throws -> [Resource] {
        guard !urls.isEmpty else { return [] }
        let hrefs = urls.map { "<d:href>\(xmlEscape($0.path(percentEncoded: true)))</d:href>" }.joined()
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:calendar-multiget xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/><c:calendar-data/></d:prop>\(hrefs)
        </c:calendar-multiget>
        """
        do {
            let (data, _) = try await send(calendar, method: "REPORT", depth: "1", body: body)
            let res = DAVResponse.parseMultistatus(data).compactMap { r -> Resource? in
                guard let ics = r.props["calendar-data"]?.text, !ics.isEmpty else { return nil }
                return Resource(url: resolve(r.href, against: calendar), etag: r.props["getetag"]?.trimmed, ics: ics)
            }
            if !res.isEmpty || urls.isEmpty { return res }
        } catch CalDAVError.http(let code, _) where code != 401 {}
        // Fallback: GET one by one.
        var out: [Resource] = []
        for u in urls {
            let (data, http) = try await send(u, method: "GET", accept: [200])
            out.append(Resource(url: u, etag: http.value(forHTTPHeaderField: "ETag"), ics: String(decoding: data, as: UTF8.self)))
        }
        return out
    }

    /// Uploads an event. Pass the known etag to update, or nil to create (fails if the name is taken).
    func put(_ url: URL, ics: String, etag: String?) async throws -> String? {
        var headers: [String: String] = [:]
        if let etag { headers["If-Match"] = etag } else { headers["If-None-Match"] = "*" }
        let (_, http) = try await send(url, method: "PUT", body: ics, contentType: "text/calendar; charset=utf-8",
                                       headers: headers, accept: [200, 201, 204])
        return http.value(forHTTPHeaderField: "ETag")
    }

    func delete(_ url: URL, etag: String?) async throws {
        var headers: [String: String] = [:]
        if let etag { headers["If-Match"] = etag }
        try await send(url, method: "DELETE", headers: headers, accept: [200, 204, 404, 410])
    }

    /// Creates a new calendar collection under the home set.
    func makeCalendar(home: URL, name: String, colorHex: String) async throws -> URL {
        let url = home.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:mkcalendar xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:ic="http://apple.com/ns/ical/">
          <d:set><d:prop>
            <d:displayname>\(xmlEscape(name))</d:displayname>
            <ic:calendar-color>\(colorHex)</ic:calendar-color>
            <c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set>
          </d:prop></d:set>
        </c:mkcalendar>
        """
        try await send(url, method: "MKCALENDAR", body: body, accept: [200, 201])
        return url
    }

    func homeSet(_ start: URL) async throws -> URL? {
        if let h = try await calendarHome(from: start) { return h }
        if let wk = URL(string: "/.well-known/caldav", relativeTo: start)?.absoluteURL { return try await calendarHome(from: wk) }
        return nil
    }

    private func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: URLSession delegate

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        // Keep the WebDAV method, body and headers across redirects (e.g. /.well-known/caldav → /remote.php/dav).
        guard let original = task.originalRequest, var newURL = request.url else { return request }
        // Some servers (Nextcloud behind a proxy, for one) redirect https://host:port to http://host:port.
        // Plain http on an https port can't work, so stay on https.
        if let from = original.url, from.scheme == "https", newURL.scheme == "http", from.host == newURL.host, from.port == newURL.port,
           var c = URLComponents(url: newURL, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            newURL = c.url ?? newURL
        }
        var r = original
        r.url = newURL
        return r
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let method = challenge.protectionSpace.authenticationMethod
        if method == NSURLAuthenticationMethodServerTrust {
            if allowSelfSigned, let trust = challenge.protectionSpace.serverTrust {
                return (.useCredential, URLCredential(trust: trust))
            }
            return (.performDefaultHandling, nil)
        }
        // Basic logins already go out with every request; answering the challenge again would
        // just send the same (rejected) password a second time and count twice against the server's limit.
        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodDefault {
            return (.performDefaultHandling, nil)
        }
        if method == NSURLAuthenticationMethodHTTPDigest {
            // On a second failure let the 401 through so it becomes a clear "wrong password" error.
            guard challenge.previousFailureCount == 0, !username.isEmpty else { return (.performDefaultHandling, nil) }
            return (.useCredential, URLCredential(user: username, password: password, persistence: .forSession))
        }
        return (.performDefaultHandling, nil)
    }
}
