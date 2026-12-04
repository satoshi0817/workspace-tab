import WorkspaceCore
import Foundation

typealias JSONObject = [String: Any]
struct NotionAPIError: LocalizedError {
    var status: Int
    var message: String
    var errorDescription: String? { "Notion API \(status): \(message)" }
}
protocol NotionRequesting {
    func request(token: String, method: String, endpoint: String, body: JSONObject?) async throws -> JSONObject
}
func richText(_ value: Any?) -> String { (value as? [JSONObject] ?? []).map { $0["plain_text"] as? String ?? (($0["text"] as? JSONObject)?["content"] as? String ?? "") }.joined() }
func titleOf(_ properties: JSONObject) -> String { richText((properties.values.compactMap { $0 as? JSONObject }.first { $0["type"] as? String == "title" })?["title"]) }
func object(_ dictionary: JSONObject, _ key: String) -> JSONObject { dictionary[key] as? JSONObject ?? [:] }
func notionPageId(_ value: String) -> String? {
    guard let url = URL(string: value), url.scheme == "https", let host = url.host,
          ["notion.so", "www.notion.so", "app.notion.com", "app.dev.notion.com", "notion.site"].contains(host) || host.hasSuffix(".notion.site") else { return nil }
    return extractId(url.path)
}
func extractId(_ value: String) -> String? {
    guard let range = value.range(of: "([0-9a-f]{32}|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})/?$", options: .regularExpression) else { return nil }
    return String(value[range]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
}

/// Refuse incomplete or stalled lists before they can replace local data.
struct NotionPagination {
    private(set) var cursor:String?
    private var seen=Set<String>()
    mutating func consume(_ response:JSONObject)throws->[JSONObject] {
        try Task.checkCancellation()
        guard let rows=response["results"] as? [JSONObject],let more=response["has_more"] as? Bool else {
            throw LVError(L("Notion APIの一覧応答が不完全なため同期を中止しました"))
        }
        if more {
            guard let next=response["next_cursor"] as? String,!next.isEmpty,seen.insert(next).inserted else {
                throw LVError(L("Notion APIのページ送りが進まないため同期を中止しました"))
            }
            cursor=next
        } else {cursor=nil}
        return rows
    }
}

actor NotionClient: NotionRequesting {
    private var nextRequestTime:TimeInterval = 0
    private let apiVersion: String
    private let transport:(any NotionRequesting)?
    init(apiVersion: String = "2025-09-03",transport:(any NotionRequesting)? = nil) { self.apiVersion = apiVersion;self.transport=transport }
    func request(token: String, method: String = "GET", endpoint: String, body: JSONObject? = nil) async throws -> JSONObject {
        if let transport {return try await transport.request(token:token,method:method,endpoint:endpoint,body:body)}
        for attempt in 0...3 {
            try Task.checkCancellation()
            // Reserve before suspension: actor reentrancy must not wake multiple
            // requests into the same rate-limit slot. Uptime ignores clock changes.
            let now=ProcessInfo.processInfo.systemUptime
            let start=max(now,nextRequestTime);nextRequestTime=start+0.35
            if start>now {try await Task.sleep(for:.seconds(start-now))}
            guard let url=URL(string:"https://api.notion.com/v1"+endpoint) else {throw LVError(L("Notion APIのURLが無効です"))}
            var request = URLRequest(url:url)
            request.httpMethod = method; request.timeoutInterval = 20
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue(apiVersion, forHTTPHeaderField: "Notion-Version")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LVError(L("Notion から応答がありません")) }
            if http.statusCode == 429 && attempt < 3 {
                let delay=Self.retryDelay(http.value(forHTTPHeaderField:"Retry-After"))
                try await Task.sleep(for:.seconds(delay));continue
            }
            return try Self.decodeResponse(data,http:http,token:token)
        }
        throw LVError(L("Notion のアクセス制限に達しました。少し待って再試行してください"))
    }
    /// Sends a file's bytes to a file upload created with POST /file_uploads (multipart form data).
    /// The bytes go to the `upload_url` Notion returned: workspaces outside production answer on another
    /// host, which refuses uploads sent to api.notion.com. A test transport receives base64 JSON instead.
    func upload(token:String,created:JSONObject,data:Data,filename:String,contentType:String)async throws->JSONObject {
        guard let id=created["id"] as? String,!id.isEmpty,id.allSatisfy({$0.isHexDigit || $0 == "-"}) else{throw LVError(L("Notion APIのURLが無効です"))}
        let fallback=URL(string:"https://api.notion.com/v1/file_uploads/\(id)/send")!
        let url=(created["upload_url"] as? String).flatMap(URL.init(string:)) ?? fallback
        guard url.scheme == "https",let host=url.host?.lowercased(),host == "notion.com" || host.hasSuffix(".notion.com"),url.path.hasSuffix("/file_uploads/\(id)/send") else{throw LVError(L("Notion APIのURLが無効です"))}
        if let transport {return try await transport.request(token:token,method:"POST",endpoint:"/file_uploads/\(id)/send",body:["host":host,"filename":filename,"content_type":contentType,"bytes":data.base64EncodedString()])}
        let now=ProcessInfo.processInfo.systemUptime
        let start=max(now,nextRequestTime);nextRequestTime=start+0.35
        if start>now {try await Task.sleep(for:.seconds(start-now))}
        let boundary="WorkspaceTabs-"+UUID().uuidString
        var body=Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(contentType)\r\n\r\n".utf8)
        body.append(data);body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request=URLRequest(url:url)
        request.httpMethod="POST";request.timeoutInterval=60;request.httpBody=body
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        // The send endpoint only reads multipart bodies under the newer API versions.
        request.setValue("2026-03-11",forHTTPHeaderField:"Notion-Version")
        request.setValue("multipart/form-data; boundary=\(boundary)",forHTTPHeaderField:"Content-Type")
        let (response,http)=try await URLSession.shared.data(for:request)
        guard let http=http as? HTTPURLResponse else{throw LVError(L("Notion から応答がありません"))}
        return try Self.decodeResponse(response,http:http,token:token)
    }
    nonisolated static func retryDelay(_ value:String?)->Double {
        guard let delay=Double(value ?? ""),delay.isFinite else{return 1}
        return min(20,max(1,delay))
    }
    nonisolated static func decodeResponse(_ data:Data,http:HTTPURLResponse,token:String)throws->JSONObject {
        let json=(try? JSONSerialization.jsonObject(with:data)) as? JSONObject
        // Proxies often return HTML for 5xx and 429. Preserve the status, and
        // never display a proxy response body which may contain private details.
        guard (200..<300).contains(http.statusCode) else {
            let message=(json?["message"] as? String ?? L("接続先から正常な応答を取得できませんでした"))
            throw NotionAPIError(status:http.statusCode,message:message.replacingOccurrences(of:token,with:"[redacted]"))
        }
        guard let json else{throw LVError(L("Notion APIからJSON形式ではない応答が返されました"))}
        if json["object"] as? String == "error" {
            throw NotionAPIError(status:json["status"] as? Int ?? http.statusCode,
                message:(json["message"] as? String ?? L("取得できませんでした")).replacingOccurrences(of:token,with:"[redacted]"))
        }
        return json
    }
    func pages(token: String, id: String) async throws -> [JSONObject] {
        var result:[JSONObject]=[];var pagination=NotionPagination()
        repeat {
            try Task.checkCancellation()
            var body:JSONObject=["page_size":100]
            if let cursor=pagination.cursor {body["start_cursor"]=cursor}
            let response=try await request(token:token,method:"POST",endpoint:"/data_sources/\(id)/query",body:body)
            result += try pagination.consume(response).filter{$0["in_trash"] as? Bool != true && $0["archived"] as? Bool != true}
        } while pagination.cursor != nil
        return result
    }
    func checkToken(_ token: String) async throws -> String {
        let me = try await request(token: token, endpoint: "/users/me")
        return object(me, "bot")["workspace_name"] as? String ?? me["name"] as? String ?? "Notion"
    }
    func resolveSource(_ input: String, token: LVToken) async throws -> LVSource {
        guard let id = extractId(URL(string: input)?.path ?? input) else { throw LVError(L("Notion のデータベース URL または ID を入力してください")) }
        let database = try? await request(token: token.token, endpoint: "/databases/\(id)")
        let dataSources = database?["data_sources"] as? [JSONObject] ?? []
        if dataSources.count > 1 { throw LVError(L("複数のデータソースがあります。追加したいデータソースの ID を入力してください")) }
        let dsId = dataSources.first?["id"] as? String ?? id
        let ds = try await request(token: token.token, endpoint: "/data_sources/\(dsId)")
        guard object(object(ds, "properties"), "URL")["type"] as? String == "url" else { throw LVError(L("URL 型の「URL」プロパティが必要です")) }
        let dbId = object(ds, "parent")["database_id"] as? String
        let resolvedDb: JSONObject
        if let database { resolvedDb = database }
        else if let dbId { resolvedDb = try await request(token: token.token, endpoint: "/databases/\(dbId)") }
        else { resolvedDb = [:] }
        let title = richText(ds["title"])
        return LVSource(id: dsId, title: title.isEmpty ? richText(resolvedDb["title"]) : title, emoji: object(resolvedDb, "icon")["emoji"] as? String,
            databaseUrl: resolvedDb["url"] as? String, tokenId: token.id)
    }
    func sync(_ state: DiskState, tokens: [LVToken]) async -> LinkData {
        var metas: [SourceMeta] = []; var links: [Link] = []
        for source in state.sources {
            do {
                guard let token = tokens.first(where: { $0.id == source.tokenId }), !token.token.isEmpty else { throw LVError(L("「\(source.title)」の接続トークンを設定してください")) }
                let ds = try await request(token: token.token, endpoint: "/data_sources/\(source.id)")
                let rows = try await pages(token: token.token, id: source.id)
                let props = object(ds, "properties")
                let legacy = object(props, "Category (Legacy)")
                let categoryProperty = props["Category"] as? JSONObject ?? legacy
                var categories: [Category] = []
                var categoryDatabaseUrl: String?
                if categoryProperty["type"] as? String == "relation" {
                    let relation = object(categoryProperty, "relation")
                    var categorySource = relation["data_source_id"] as? String
                    if categorySource == nil, let dbId = relation["database_id"] as? String {
                        let db = try await request(token: token.token, endpoint: "/databases/\(dbId)")
                        let sources = db["data_sources"] as? [JSONObject] ?? []
                        guard sources.count == 1 else { throw LVError(L("カテゴリ DB のデータソースを特定できません")) }
                        categorySource = sources.first?["id"] as? String
                    }
                    guard let categorySource else { throw LVError(L("カテゴリ DB を取得できません")) }
                    let catDs = try await request(token: token.token, endpoint: "/data_sources/\(categorySource)")
                    guard object(object(catDs, "properties"), "Order")["type"] as? String == "number" else { throw LVError(L("カテゴリ DB には数値型の Order が必要です")) }
                    let categoryRows = try await pages(token: token.token, id: categorySource)
                    categories = sortedCategories(categoryRows.map { page in
                        let p = object(page, "properties")
                        return Category(id: page["id"] as? String, name: titleOf(p), workspaceID: richText(object(p,"Workspace ID")["rich_text"]).trimmingCharacters(in:.whitespacesAndNewlines), color: "default", order: object(p, "Order")["number"] as? Double)
                    })
                    if let dbId = object(catDs, "parent")["database_id"] as? String {
                        let db = try await request(token: token.token, endpoint: "/databases/\(dbId)")
                        categoryDatabaseUrl = db["url"] as? String
                    }
                } else {
                    categories = (object(categoryProperty, "select")["options"] as? [JSONObject] ?? []).map { Category(name: $0["name"] as? String ?? "", color: $0["color"] as? String ?? "default") }
                }
                let tags = (object(object(props, "Tags"), "multi_select")["options"] as? [JSONObject] ?? []).map { Tag(name: $0["name"] as? String ?? "", color: $0["color"] as? String ?? "default") }
                var sourceLinks: [Link] = []
                for row in rows {
                    let p = object(row, "properties")
                    guard let url = object(p, "URL")["url"] as? String, !url.isEmpty, let id = row["id"] as? String else { continue }
                    var category: Category?
                    if categoryProperty["type"] as? String == "relation" {
                        let value = p["Category"] as? JSONObject ?? object(p,"Category (Legacy)")
                        let ids = value["relation"] as? [JSONObject] ?? []
                        guard ids.count <= 1, value["has_more"] as? Bool != true else { throw LVError(L("「\(titleOf(p))」のカテゴリは1件にしてください")) }
                        if let cid = ids.first?["id"] as? String {
                            guard let found = categories.first(where: { $0.id == cid }) else { throw LVError(L("カテゴリ DB のアクセス権を確認してください")) }; category = found
                        }
                    } else {
                        let value = p["Category"] as? JSONObject ?? p["Category (Legacy)"] as? JSONObject ?? [:]
                        let selected = object(value, "select")
                        if let name = selected["name"] as? String { category = Category(name: name, color: selected["color"] as? String ?? "default") }
                    }
                    let connectionValue = object(p, "Connection")
                    let connection = object(connectionValue, "select")["name"] as? String ?? connectionValue["rich_text"].map { richText($0) }
                    var link = Link(id: id, sourceId: source.id, name: titleOf(p), url: url, category: category,
                        tags: (object(p, "Tags")["multi_select"] as? [JSONObject] ?? []).map { Tag(name: $0["name"] as? String ?? "", color: $0["color"] as? String ?? "default") },
                        app: object(object(p, "App"), "select")["name"] as? String ?? "Default", description: richText(object(p, "Description")["rich_text"]),
                        pinned: object(p, "Pinned")["checkbox"] as? Bool ?? false, order: object(p, "Order")["number"] as? Double,
                        notionUrl: row["url"] as? String ?? "https://notion.so/\(id)", connection: connection, editedTime:row["last_edited_time"] as? String, workspaceLinkID:richText(object(p,"Workspace Tabs ID")["rich_text"]),workspaceRef:richText(object(p,"Workspace Tab")["rich_text"]),workspaceName:richText(object(p,"Workspace Tab Name")["rich_text"]))
                    let old = state.data?.links.first { $0.key == link.key }
                    do {
                        let iconPage = try await resolveIcon(row: row, link: link, sourceToken: token, tokens: tokens)
                        let icon = object(iconPage, "icon")
                        link.emoji = icon["emoji"] as? String
                        if let imageUrl = iconURL(icon) {
                            do { link.iconPath = try await downloadIcon(imageUrl, page: iconPage) }
                            catch { link.iconPath = existingIcon(old?.iconPath); link.iconError = L("画像を取得できません: \(error.localizedDescription)") }
                        }
                    } catch {
                        link.iconPath = existingIcon(old?.iconPath); link.emoji = old?.emoji
                        link.iconError = L("リンク先を取得できません。接続のトークンとページの共有設定を確認してください。\n\(error.localizedDescription)")
                    }
                    sourceLinks.append(link)
                }
                links += sortLinks(sourceLinks)
                metas.append(SourceMeta(id: source.id, categories: categories, tags: tags, categoryDatabaseUrl: categoryDatabaseUrl))
            } catch {
                links += state.data?.links.filter { $0.sourceId == source.id } ?? []
                var old = state.data?.sources.first { $0.id == source.id } ?? SourceMeta(id: source.id, categories: [], tags: [])
                old.error = error.localizedDescription; metas.append(old)
            }
        }
        return LinkData(syncedAt: ISO8601DateFormatter().string(from: Date()), sources: metas, links: links)
    }
    private func resolveIcon(row: JSONObject, link: Link, sourceToken: LVToken, tokens: [LVToken]) async throws -> JSONObject {
        if row["icon"] is JSONObject { return row }
        guard let id = notionPageId(link.url), id.replacingOccurrences(of: "-", with: "") != link.id.replacingOccurrences(of: "-", with: "") else { return row }
        let candidates: [LVToken]
        if let connection = link.connection, !connection.isEmpty {
            candidates = tokens.filter { $0.id == connection || $0.label == connection }
            guard candidates.count == 1 else { throw LVError(L("Connection「\(connection)」に一致する接続を1件登録してください")) }
        } else { candidates = [sourceToken] + tokens.filter { $0.id != sourceToken.id } }
        var lastError: Error = LVError(L("使用できる接続がありません"))
        for token in candidates {
            do {
                let page = try await request(token: token.token, endpoint: "/pages/\(id)")
                guard page["object"] as? String == "page", (page["id"] as? String)?.replacingOccurrences(of: "-", with: "") == id.replacingOccurrences(of: "-", with: "") else { throw LVError(L("リンク先のページ情報がありません")) }
                return page
            } catch { lastError = error }
        }
        throw lastError
    }
    private func iconURL(_ icon: JSONObject) -> URL? {
        guard let type = icon["type"] as? String, type != "emoji" else { return nil }
        if type == "icon", let name = object(icon, "icon")["name"] as? String {
            let color = object(icon, "icon")["color"] as? String ?? "gray"
            let safeName = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            return URL(string: "https://www.notion.so/icons/\(safeName)_\(color == "default" ? "gray" : color).svg")
        }
        return (object(icon, type)["url"] as? String).flatMap(URL.init(string:))
    }
    private func existingIcon(_ path: String?) -> String? {
        guard let path, URL(fileURLWithPath: path).deletingLastPathComponent() == Storage.icons,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }
    func downloadIcon(_ url: URL, page: JSONObject, directory:URL = Storage.icons) async throws -> String {
        guard ["https", "http"].contains(url.scheme ?? "") else { throw LVError(L("非対応の画像 URL です")) }
        let stamp=(page["last_edited_time"] as? String ?? "").replacingOccurrences(of:":",with:"-")
        let pageID=(page["id"] as? String).flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
        let prefix=pageID.map{"\($0)-\(stamp)"}
        if let prefix,!stamp.isEmpty,!stamp.contains("/") {
            for ext in ["png","jpg","gif","webp","svg"] {
                let file=directory.appendingPathComponent("\(prefix).\(ext)")
                if FileManager.default.fileExists(atPath:file.path) {return file.path}
            }
        }
        var request = URLRequest(url: url); request.timeoutInterval = 10
        request.setValue("NotionLinkViewer/1.0", forHTTPHeaderField: "User-Agent")
        let (temporary, response) = try await URLSession.shared.download(for: request)
        defer {try? FileManager.default.removeItem(at:temporary)}
        let bytes=(try FileManager.default.attributesOfItem(atPath:temporary.path)[.size] as? NSNumber)?.intValue ?? Int.max
        let types = ["image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp", "image/svg+xml": "svg"]
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let ext = types[response.mimeType?.lowercased() ?? ""], bytes <= 10_000_000 else { throw LVError(L("対応する画像を取得できませんでした")) }
        let safePrefix = (prefix != nil && !stamp.isEmpty && !stamp.contains("/")) ? prefix! : UUID().uuidString
        let file = directory.appendingPathComponent("\(safePrefix).\(ext)")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let data=try Data(contentsOf:temporary,options:.mappedIfSafe)
        try data.write(to:file,options:.atomic)
        return file.path
    }
}
