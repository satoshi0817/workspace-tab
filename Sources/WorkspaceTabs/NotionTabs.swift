import Foundation
import AppKit
import CryptoKit
import WorkspaceCore

struct NotionSnapshotRow:Identifiable {
    var id:String
    var name:String
    var updated:String
}
extension NotionLibrary {
    func connectTabDatabase(input:String,tokenID:String)async throws {
        guard let id=extractId(URL(string:input)?.path ?? input) else{throw LVError(L("TabsデータベースのURLを入力してください"))}
        let secret=try token(tokenID)
        let database=try? await client.request(token:secret,endpoint:"/databases/\(id)")
        let sources=database?["data_sources"] as? [JSONObject] ?? []
        guard sources.count <= 1 else{throw LVError(L("データソースIDを直接入力してください"))}
        let sid=sources.first?["id"] as? String ?? id
        let ds=try await client.request(token:secret,endpoint:"/data_sources/\(sid)")
        try Self.validateTabSchema(ds)
        state.tabSourceID=sid;state.tabTokenID=tokenID;state.tabDatabaseURL=database?["url"] as? String ?? input
        state.tabPageID=nil;state.lastTabDigest=nil;state.tabWriteUncertain=false;try persist()
    }
    func createTabDatabase(tokenID:String)async throws {
        let secret=try token(tokenID)
        let created=try await setup.createTabs(token:secret,title:"Workspace Tabs Backup")
        try Self.validateTabSchema(try await client.request(token:secret,endpoint:"/data_sources/\(created.sourceId)"))
        state.tabSourceID=created.sourceId;state.tabTokenID=tokenID;state.tabDatabaseURL=created.url
        state.tabPageID=nil;state.lastTabDigest=nil;state.tabWriteUncertain=false;try persist()
    }
    static func validateTabSchema(_ ds:JSONObject)throws {
        let props=object(ds,"properties")
        for (name,type) in ["Name":"title","Device":"rich_text","Snapshot":"rich_text","Updated":"date"] {
            guard object(props,name)["type"] as? String == type else{throw LVError(L("Tabs DBには\(type)型の「\(name)」が必要です。新規セットアップで自動作成できます。"))}
        }
    }
    static func tabBackup(store:BrowserStore,includePages:Bool)throws->BrowserBackup {
        var session=store.session
        session.windowFrame=nil;session.splitStateRecorded=true
        if !includePages {session.splitWorkspaceID=nil;session.splitPageID=nil;session.splitSidePageIDs=nil}
        // Favorites synced with a Notion database already live there; only this Mac's own ones travel here.
        // An empty list (not nil) tells a restore that this snapshot carries favorites.
        session.favorites=(session.favorites ?? []).filter{$0.notionSourceID == nil}.map {link in
            var link=link;link.notionPageID=nil;link.notionEditedTime=nil;link.importKey=nil
            link.url=BrowserAddress.url(link.url).map(BrowserAddress.savedURL) ?? link.url;return link
        }
        for i in session.profiles.indices {session.profiles[i].accountNote=""}
        for i in session.workspaces.indices {
            session.workspaces[i].homeURL=BrowserAddress.url(session.workspaces[i].homeURL).map(BrowserAddress.savedURL) ?? "about:blank"
            if !includePages {
                var page=BrowserPage(url:session.workspaces[i].homeURL);page.id=session.workspaces[i].id
                session.workspaces[i].pages=[page];session.workspaces[i].selectedPageID=page.id
            } else {
                for j in session.workspaces[i].pages.indices {
                    session.workspaces[i].pages[j].url=BrowserAddress.url(session.workspaces[i].pages[j].url).map(BrowserAddress.savedURL) ?? "about:blank"
                }
            }
        }
        var icons:[String:Data]=[:]
        let names=session.workspaces.flatMap{w in [w.iconFile].compactMap{$0}+w.pages.compactMap(\.tabIconFile)+w.resolvedTabGroups.compactMap(\.iconFile)}+(session.favorites ?? []).compactMap(\.iconFile)
        for name in Set(names) where name == URL(fileURLWithPath:name).lastPathComponent {
            icons[name]=try? Data(contentsOf:store.directory.appendingPathComponent("Icons").appendingPathComponent(name))
        }
        return BrowserBackup(session:try session.validated(),icons:icons,preferences:AppPreferences.current(sites:store.sites.values))
    }
    /// Snapshots live in code blocks in the row's page body. The Snapshot property holds this manifest,
    /// written only after the body is complete, so a save that stops half way never changes what a restore reads.
    struct SnapshotManifest:Codable {var format=2;var bytes:Int;var sha256:String;var blocks:[String]}
    static let snapshotMarker="Workspace Tabs snapshot"
    static let snapshotLimit=10_000_000
    nonisolated static let textPiece=1800, piecesPerBlock=40, blocksPerRequest=3
    static func pieces(_ text:String,size:Int=textPiece)->[String] {
        var result:[String]=[];var remaining=text[...]
        while !remaining.isEmpty {let part=String(remaining.prefix(size));result.append(part);remaining=remaining.dropFirst(part.count)}
        return result
    }
    static func blockKey(_ id:String)->String {id.replacingOccurrences(of:"-",with:"").lowercased()}
    private func rowProperties(_ snapshot:String)->JSONObject {
        ["Name":["title":Self.text(state.deviceName)],"Device":["rich_text":Self.text(state.deviceID)],"Snapshot":["rich_text":Self.pieces(snapshot).flatMap{Self.text($0)}],"Updated":["date":["start":ISO8601DateFormatter().string(from:Date())]]]
    }
    /// The snapshot code blocks in a row's body, in page order, with their text.
    private func snapshotBlocks(page:String,secret:String)async throws->[(id:String,text:String)] {
        var result:[(id:String,text:String)]=[];var pagination=NotionPagination()
        repeat {
            var endpoint="/blocks/\(page)/children?page_size=100"
            if let cursor=pagination.cursor {endpoint += "&start_cursor="+cursor}
            for block in try pagination.consume(try await client.request(token:secret,endpoint:endpoint)) {
                let code=object(block,"code")
                guard block["type"] as? String == "code",richText(code["caption"]) == Self.snapshotMarker,let id=block["id"] as? String else{continue}
                result.append((id,richText(code["rich_text"])))
            }
        } while pagination.cursor != nil
        return result
    }
    func saveTabs()async throws {
        guard let store,let sid=state.tabSourceID,let tokenID=state.tabTokenID else{throw LVError(L("タブ保存用のDBを設定してください"))}
        let secret=try token(tokenID)
        try Self.validateTabSchema(try await client.request(token:secret,endpoint:"/data_sources/\(sid)"))
        let backup=try Self.tabBackup(store:store,includePages:state.includePages)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let data=try encoder.encode(backup)
        guard data.count<=Self.snapshotLimit,let payload=String(data:data,encoding:.utf8) else{throw LVError(L("タブ情報が保存上限10MBを超えました。画像やタブを減らしてください。"))}
        let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        if state.lastTabDigest == digest {return}
        if state.tabPageID == nil {
            let rows=try await client.pages(token:secret,id:sid)
            let matches=rows.filter{richText(object(object($0,"properties"),"Device")["rich_text"]) == state.deviceID}
            guard matches.count<=1 else{throw LVError(L("同じMacの保存行が複数あります。Notionで確認してください。"))}
            state.tabPageID=matches.first?["id"] as? String
            if state.tabPageID == nil && state.tabWriteUncertain {throw LVError(L("タブ保存行の作成結果が不明です。重複作成を避けて停止しました。"))}
        }
        if let pageID=state.tabPageID {
            let row=try await client.request(token:secret,endpoint:"/pages/\(pageID)")
            guard object(row,"parent")["data_source_id"] as? String == sid,richText(object(object(row,"properties"),"Device")["rich_text"]) == state.deviceID,row["in_trash"] as? Bool != true else{throw LVError(L("タブの保存行が移動・削除されています。DBを接続し直してください。"))}
        } else {
            // The row starts empty; it only points at a snapshot once its body has been written.
            state.tabWriteUncertain=true;try persist()
            let created=try await client.request(token:secret,method:"POST",endpoint:"/pages",body:["parent":["data_source_id":sid],"properties":rowProperties("")])
            guard let id=created["id"] as? String else{throw LVError(L("タブの保存結果が確認できません"))}
            state.tabPageID=id;state.tabWriteUncertain=false;try persist()
        }
        let pageID=state.tabPageID!
        let blocks=Self.pieces(payload).chunked(Self.piecesPerBlock).map {texts->JSONObject in
            ["object":"block","type":"code","code":["language":"json","caption":Self.text(Self.snapshotMarker),"rich_text":texts.flatMap{Self.text($0)}]]
        }
        var written:[String]=[]
        for batch in blocks.chunked(Self.blocksPerRequest) {
            let result=try await client.request(token:secret,method:"PATCH",endpoint:"/blocks/\(pageID)/children",body:["children":batch])
            let ids=(result["results"] as? [JSONObject] ?? []).compactMap{$0["id"] as? String}
            guard ids.count == batch.count else{throw LVError(L("タブの保存結果が確認できません"))}
            written += ids
        }
        let manifest=String(data:try encoder.encode(SnapshotManifest(bytes:data.count,sha256:digest,blocks:written)),encoding:.utf8)!
        let result=try await client.request(token:secret,method:"PATCH",endpoint:"/pages/\(pageID)",body:["properties":rowProperties(manifest)])
        guard result["id"] as? String != nil else{throw LVError(L("タブの保存結果が確認できません"))}
        state.lastTabDigest=digest;try persist()
        // Earlier copies are now unused. If removing them fails, the next save clears them.
        let keep=Set(written.map(Self.blockKey))
        if let stale=try? await snapshotBlocks(page:pageID,secret:secret) {
            for block in stale where !keep.contains(Self.blockKey(block.id)) {_=try? await client.request(token:secret,method:"DELETE",endpoint:"/blocks/\(block.id)")}
        }
    }
    func listSnapshots()async throws {
        guard let sid=state.tabSourceID,let tid=state.tabTokenID else{throw LVError(L("Tabs DBを接続してください"))}
        let rows=try await client.pages(token:token(tid),id:sid)
        snapshots=rows.compactMap {row in
            guard let id=row["id"] as? String else{return nil}
            let props=object(row,"properties")
            return NotionSnapshotRow(id:id,name:titleOf(props),updated:object(object(props,"Updated"),"date")["start"] as? String ?? "")
        }
    }
    func readSnapshot(_ id:String)async throws->BrowserBackup {
        guard let tid=state.tabTokenID,let sid=state.tabSourceID else{throw LVError(L("Tabs DBを接続してください"))}
        let row=try await client.request(token:token(tid),endpoint:"/pages/\(id)")
        guard object(row,"parent")["data_source_id"] as? String == sid else{throw LVError(L("保存先が一致しません"))}
        let property=object(object(row,"properties"),"Snapshot")
        var payload=richText(property["rich_text"])
        if (property["rich_text"] as? [JSONObject] ?? []).count >= 25,let propertyID=property["id"] as? String {
            var pagination=NotionPagination();payload=""
            repeat {
                let cursor=pagination.cursor
                var endpoint="/pages/\(id)/properties/\(propertyID)?page_size=100"
                if let cursor {endpoint += "&start_cursor="+cursor}
                let page=try await client.request(token:token(tid),endpoint:endpoint)
                payload += richText(try pagination.consume(page).map{object($0,"rich_text")})
                guard payload.utf8.count<=160_000 else{throw LVError(L("保存データが不正です"))}
            } while pagination.cursor != nil
        }
        guard var data=payload.data(using:.utf8),data.count<=160_000 else{throw LVError(L("保存データが不正です"))}
        if let manifest=try? JSONDecoder().decode(SnapshotManifest.self,from:data),manifest.format == 2 {
            guard manifest.bytes<=Self.snapshotLimit,!manifest.blocks.isEmpty else{throw LVError(L("保存データが不正です"))}
            var texts:[String:String]=[:]
            for block in try await snapshotBlocks(page:id,secret:token(tid)) {texts[Self.blockKey(block.id)]=block.text}
            let parts=manifest.blocks.compactMap{texts[Self.blockKey($0)]}
            guard parts.count == manifest.blocks.count else{throw LVError(L("保存データの一部がNotionにありません。保存し直してください。"))}
            data=Data(parts.joined().utf8)
            guard data.count == manifest.bytes,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == manifest.sha256 else{throw LVError(L("保存データが不正です"))}
        } else if payload.isEmpty {throw LVError(L("この行の保存はまだ完了していません。"))}
        let backup=try JSONDecoder().decode(BrowserBackup.self,from:data);_=try backup.session.validated()
        return backup
    }
}

extension Array {
    func chunked(_ size:Int)->[[Element]] {stride(from:0,to:count,by:size).map{Array(self[$0..<Swift.min($0+size,count)])}}
}
