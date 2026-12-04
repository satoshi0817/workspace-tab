import Foundation
import AppKit
import WorkspaceCore

actor CloudFixture:NotionRequesting {
    let source="10000000-0000-4000-8000-000000000099"
    let database="10000000-0000-4000-8000-000000000098"
    var rows:[String:JSONObject]=[:]
    var props:JSONObject=["Name":["type":"title"],"URL":["type":"url"],"Pinned":["type":"checkbox"],"Category":["type":"select","select":["options":[]]]]
    var revision=0
    var writeCount=0
    var loseCreateResponse=false
    func loseNextCreate(){loseCreateResponse=true}
    func editRemotely(_ id:String){revision += 1;rows[id]?["last_edited_time"]="r\(revision)";var p=object(rows[id] ?? [:],"properties");p["Name"]=["type":"title","title":[["type":"text","text":["content":"Remote edited"]]]];rows[id]?["properties"]=p}
    func count()->Int {writeCount}
    func request(token:String,method:String,endpoint:String,body:JSONObject?) async throws->JSONObject {
        precondition(token == "test-secret")
        if endpoint == "/data_sources/\(source)" {
            if method == "PATCH" {for (key,var value) in object(body ?? [:],"properties").mapValues({$0 as! JSONObject}) {value["type"]=value.keys.first!;props[key]=value}}
            return ["id":source,"parent":["database_id":database],"properties":props]
        }
        if endpoint == "/databases/\(database)" {return ["url":"https://www.notion.so/\(database)"]}
        if endpoint == "/data_sources/\(source)/query" {return ["results":Array(rows.values).filter{$0["in_trash"] as? Bool != true},"has_more":false]}
        if method == "GET",endpoint.hasPrefix("/pages/") {return rows[String(endpoint.dropFirst(7))]!}
        if endpoint == "/pages" || (endpoint.hasPrefix("/pages/") && method == "PATCH") {
            let creating=endpoint == "/pages"
            let id=creating ? UUID().uuidString:String(endpoint.dropFirst(7))
            var row=rows[id] ?? ["id":id,"parent":["data_source_id":source]]
            var p=object(row,"properties")
            for (name,var value) in object(body ?? [:],"properties").mapValues({$0 as! JSONObject}) {value["type"]=value.keys.first!;p[name]=value}
            revision += 1;writeCount += 1;row["properties"]=p;row["last_edited_time"]="r\(revision)";row["in_trash"]=body?["in_trash"] ?? false
            rows[id]=row
            if creating && loseCreateResponse {loseCreateResponse=false;throw URLError(.networkConnectionLost)}
            return row
        }
        throw LVError("Unexpected fixture call \(method) \(endpoint)")
    }
}
/// A Tabs database whose rows keep their snapshot in page-body blocks.
actor TabsFixture:NotionRequesting {
    let source="20000000-0000-4000-8000-000000000042"
    var rows:[String:JSONObject]=[:]
    var bodies:[String:[JSONObject]]=[:]
    var failNextRowUpdate=false
    var files:[String:Data]=[:]
    var uploads=0
    func failRowUpdate(){failNextRowUpdate=true}
    func uploadCount()->Int {uploads}
    func imageCount(_ page:String)->Int {bodies[page]?.filter{$0["type"] as? String == "image"}.count ?? 0}
    func dropFiles(){files=[:]}
    func file(_ id:String)throws->Data {guard let data=files[id] else{throw URLError(.fileDoesNotExist)};return data}
    func setRow(_ id:String,_ row:JSONObject){rows[id]=row}
    func blockCount(_ page:String)->Int {bodies[page]?.count ?? 0}
    func request(token:String,method:String,endpoint:String,body:JSONObject?) async throws->JSONObject {
        precondition(token == "test-secret")
        if endpoint == "/data_sources/\(source)" {return ["id":source,"properties":["Name":["type":"title"],"Device":["type":"rich_text"],"Snapshot":["type":"rich_text"],"Updated":["type":"date"]]]}
        if endpoint == "/data_sources/\(source)/query" {return ["results":Array(rows.values),"has_more":false]}
        if endpoint == "/pages",method == "POST" {
            let id=UUID().uuidString.lowercased()
            rows[id]=["id":id,"parent":["data_source_id":source],"properties":properties(object(body ?? [:],"properties"),into:[:])]
            return rows[id]!
        }
        if endpoint.hasPrefix("/pages/") {
            let id=String(endpoint.dropFirst(7))
            guard var row=rows[id] else{throw LVError("missing row")}
            if method == "PATCH" {
                if failNextRowUpdate {failNextRowUpdate=false;throw URLError(.networkConnectionLost)}
                row["properties"]=properties(object(body ?? [:],"properties"),into:object(row,"properties"));rows[id]=row
            }
            return row
        }
        if endpoint == "/file_uploads",method == "POST" {
            // Like a workspace outside production: the upload has to go to the host Notion names.
            uploads += 1;let id=UUID().uuidString.lowercased()
            return ["id":id,"status":"pending","upload_url":"https://api-dev.notion.com/v1/file_uploads/\(id)/send"]
        }
        if endpoint.hasPrefix("/file_uploads/"),endpoint.hasSuffix("/send") {
            let id=String(endpoint.dropFirst(14).dropLast(5))
            precondition(body?["host"] as? String == "api-dev.notion.com","Uploads go to the upload_url host")
            files[id]=Data(base64Encoded:body?["bytes"] as? String ?? "")
            return ["id":id,"status":"uploaded"]
        }
        if endpoint.hasPrefix("/blocks/") {
            let rest=endpoint.dropFirst(8)
            if method == "DELETE" {let id=String(rest);for key in bodies.keys {bodies[key]?.removeAll{$0["id"] as? String == id}};return ["id":id]}
            let page=String(rest.prefix{$0 != "/"})
            if method == "PATCH" {
                // Notion returns block IDs in either form; the reader must not depend on it.
                let added=(body?["children"] as? [JSONObject] ?? []).map{block->JSONObject in
                    var block=block;block["id"]=UUID().uuidString.replacingOccurrences(of:"-",with:"")
                    // Notion turns an attached upload into a file with a temporary URL.
                    if block["type"] as? String == "image" {
                        let image=object(block,"image"),upload=object(image,"file_upload")["id"] as! String
                        precondition(files[upload] != nil,"Only sent uploads can be attached")
                        block["image"]=["type":"file","file":["url":"https://files.test/\(upload)"],"caption":image["caption"] ?? []]
                    }
                    return block
                }
                bodies[page,default:[]] += added
                return ["results":added]
            }
            // Two blocks per page, so reading has to follow the cursor.
            let all=bodies[page] ?? [],start=Int(URLComponents(string:"x"+rest)?.queryItems?.first{$0.name == "start_cursor"}?.value ?? "0")!
            let end=min(start+2,all.count)
            return ["results":Array(all[start..<end]),"has_more":end<all.count,"next_cursor":end<all.count ? String(end) as Any:NSNull()]
        }
        throw LVError("Unexpected tabs fixture call \(method) \(endpoint)")
    }
    private func properties(_ incoming:JSONObject,into existing:JSONObject)->JSONObject {
        var result=existing
        for (name,value) in incoming {var value=value as! JSONObject;value["type"]=value.keys.first!;result[name]=value}
        return result
    }
}
@MainActor enum NotionCloudChecks {
    static func run()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=BrowserStore(directory:root)
        defer{store.shutdown()}
        let fixture=CloudFixture(),client=NotionClient(transport:fixture)
        let manager=NotionLibrary(store:store,client:client,credentials:{_ in "test-secret"})
        let sid=fixture.source
        manager.state.sources=[LVSource(id:sid,title:"Test",tokenId:"test")]
        manager.state.tokens=[TokenInfo(id:"test",label:"Test")]
        precondition(!manager.state.enabled && !manager.state.saveTabs,"Cloud storage must be opt in")
        await manager.sync();let initial=await fixture.count();precondition(initial == 0)
        manager.state.enabled=true
        var value=FavoriteLink(title:"Local",url:"https://example.com",workspaceID:store.selected!.id)
        value.notionSourceID=sid;value.category="Work"
        store.session.favorites=[value]
        try manager.enqueue(value)
        await manager.sync()
        precondition(manager.state.edits.isEmpty && store.favorites.count == 1)
        value=store.favorites[0]
        precondition(value.notionPageID != nil && value.notionEditedTime != nil)
        let afterCreate=await fixture.count();precondition(afterCreate == 1)
        await fixture.editRemotely(value.notionPageID!)
        value.title="Local competing edit";store.session.favorites=[value]
        try manager.enqueue(value);await manager.sync()
        let afterConflict=await fixture.count();precondition(afterConflict == afterCreate,"Conflict cannot overwrite remote changes")
        precondition(manager.state.edits[0].failure != nil && store.favorites[0].title == "Local competing edit")
        manager.state.edits=[];await manager.sync()
        precondition(store.favorites[0].title == "Remote edited")
        var lost=FavoriteLink(title:"Lost response",url:"https://example.org",workspaceID:store.selected!.id);lost.notionSourceID=sid
        store.session.favorites?.append(lost);try manager.enqueue(lost)
        await fixture.loseNextCreate();await manager.sync()
        precondition(manager.state.edits.first?.uncertain == true)
        precondition(store.favorites.count == 2,"A pending create must not appear twice in the launcher")
        manager.state.edits[0].failure=nil;await manager.sync()
        precondition(manager.state.edits.isEmpty)
        let rows=try await client.pages(token:"test-secret",id:sid)
        precondition(rows.filter{titleOf(object($0,"properties")) == "Lost response"}.count == 1,"A committed create with lost response must not duplicate")
        var snapshot=store.session
        snapshot.profiles[0].accountNote="private account memo"
        snapshot.workspaces[0].pages[0].url="https://example.com/?access_token=secret&view=safe"
        store.session=snapshot
        let backup=try NotionLibrary.tabBackup(store:store,includePages:true)
        let bytes=try JSONEncoder().encode(backup),json=String(data:bytes,encoding:.utf8)!
        precondition(!json.contains("private account memo") && !json.contains("access_token") && !json.contains("test-secret"))
        precondition(backup.session.favorites?.isEmpty == true,"Favorites synced with Notion are not copied into the tab snapshot")
        let config1=try NotionLibrary.tabBackup(store:store,includePages:false)
        let config2=try NotionLibrary.tabBackup(store:store,includePages:false)
        precondition(config1.session == config2.session,"Configuration-only snapshots must have stable identifiers")
        store.notion=manager
        let workspaceID=store.selected!.id
        let tab=store.addPage(to:workspaceID,url:"https://example.net/article?view=full",load:false)!
        let ref=PageReference(workspaceID:workspaceID,pageID:tab.pageID)
        store.updatePage(workspaceID,tab.pageID,url:nil,title:"Open tab favorite")
        let category=Category(name:"Work",color:"default")
        precondition(store.savePageFavorite(ref,sourceID:sid,category:category))
        precondition(store.savePageFavorite(ref,sourceID:sid,category:category))
        try await BrowserChecks.wait {
            !manager.busy && store.favorites.contains{$0.title == "Open tab favorite" && $0.notionPageID != nil}
        }
        let tabRows=try await client.pages(token:"test-secret",id:sid).filter{
            titleOf(object($0,"properties")) == "Open tab favorite"
        }
        precondition(tabRows.count == 1)
        let properties=object(tabRows[0],"properties")
        precondition(object(properties,"URL")["url"] as? String == "https://example.net/article?view=full")
        precondition(object(object(properties,"Category"),"select")["name"] as? String == "Work")
        precondition(richText(object(properties,"Workspace Tab")["rich_text"]) == workspaceID.uuidString)
        let databaseURL=try await manager.favoriteDatabaseURL(manager.state.sources[0])
        let databaseID=await fixture.database
        precondition(databaseURL.absoluteString == "https://www.notion.so/\(databaseID)")
        print("PASS An open tab saves its category once and the launcher resolves the parent database URL")
        let disk=try Data(contentsOf:manager.file)
        precondition(!String(data:disk,encoding:.utf8)!.contains("test-secret"))
        let corrupted=Data("broken-json".utf8);try corrupted.write(to:manager.file)
        let unreadable=NotionLibrary(store:store,client:client,credentials:{_ in "test-secret"})
        unreadable.save()
        let preserved=try Data(contentsOf:manager.file);precondition(preserved == corrupted,"Unreadable configuration must never be overwritten")
        print("PASS Notion cloud: opt-in, create, conflict protection, lost-response recovery, secret-free configuration, stable snapshots")
        try await tabSnapshots()
    }
    /// Full snapshots in the page body: no 160KB ceiling, a failed save never changes what restores,
    /// and a restore on another Mac brings back the open tabs, local favorites and site settings.
    static func tabSnapshots()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=BrowserStore(directory:root.appendingPathComponent("mac-a"))
        defer{store.shutdown()}
        let fixture=TabsFixture(),client=NotionClient(transport:fixture)
        let manager=NotionLibrary(store:store,client:client,credentials:{_ in "test-secret"})
        manager.state.tabSourceID=fixture.source;manager.state.tabTokenID="test";manager.state.includePages=true
        let wid=store.session.workspaces[0].id
        for index in 0..<600 {store.session.workspaces[0].pages.append(BrowserPage(url:"https://example.com/tabs/\(index)/"+String(repeating:"a",count:300)))}
        store.session.workspaces[0].name="Before"
        let drawn=NSImage(size:NSSize(width:64,height:64),flipped:false){rect in NSColor.systemTeal.setFill();rect.fill();return true}
        let iconName=store.saveIcon(drawn)!
        store.session.workspaces[0].iconFile=iconName
        manager.fetchFile={url in try await fixture.file(url.lastPathComponent)}
        var local=FavoriteLink(title:"Local only",url:"https://example.com/local",workspaceID:wid)
        var synced=FavoriteLink(title:"Synced",url:"https://example.com/synced",workspaceID:wid);synced.notionSourceID="db";synced.notionPageID="p"
        store.session.favorites=[local,synced]
        let profile=store.session.profiles[0].id
        try store.sites.set(SitePreference(profileID:profile,origin:"https://example.com",zoom:1.5))
        try await manager.saveTabs()
        let pageID=manager.state.tabPageID!
        let firstBlocks=await fixture.blockCount(pageID)
        var snapshot=try await manager.readSnapshot(pageID)
        let size=try JSONEncoder().encode(snapshot).count
        precondition(size>160_000 && firstBlocks>1,"Snapshots larger than the old 160KB property limit are stored across body blocks")
        let iconBytes=try Data(contentsOf:store.directory.appendingPathComponent("Icons").appendingPathComponent(iconName))
        let firstUploads=await fixture.uploadCount()
        precondition(snapshot.icons[iconName] == iconBytes && firstUploads == 1 && manager.missingIcons == 0,"Images are attached to the page and come back byte for byte")
        precondition(snapshot.session.workspaces[0].pages.count == 601 && snapshot.session.favorites?.map(\.title) == ["Local only"] && snapshot.preferences?.sites?.first?.zoom == 1.5,"Snapshot carries open tabs, this Mac's favorites and site settings")
        store.session.workspaces[0].name="After"
        await fixture.failRowUpdate()
        var failed=false
        do {try await manager.saveTabs()} catch {failed=true}
        snapshot=try await manager.readSnapshot(pageID)
        precondition(failed && snapshot.session.workspaces[0].name == "Before","A save that stops before the row is updated still restores the previous snapshot")
        try await manager.saveTabs()
        snapshot=try await manager.readSnapshot(pageID)
        let finalBlocks=await fixture.blockCount(pageID)
        let finalImages=await fixture.imageCount(pageID),finalUploads=await fixture.uploadCount()
        precondition(snapshot.session.workspaces[0].name == "After" && finalBlocks == firstBlocks && finalImages == 1 && finalUploads == 1,"The next save completes, reuses the unchanged image and removes earlier and unfinished copies")
        // Restore on another Mac that has its own synced favorite.
        let other=BrowserStore(directory:root.appendingPathComponent("mac-b"))
        defer{other.shutdown()}
        var theirs=FavoriteLink(title:"Their synced",url:"https://example.com/theirs",workspaceID:other.session.workspaces[0].id);theirs.notionSourceID="db"
        local.title="Their local";other.session.favorites=[theirs,local]
        snapshot.preferences=snapshot.preferences?.sitesOnly
        try other.replaceWithBackup(snapshot)
        precondition(other.session.workspaces.map(\.name) == ["After"] && other.session.workspaces[0].pages.count == 601,"Replacing restores the saved app tabs and open tabs")
        precondition(Set(other.favorites.map(\.title)) == ["Their synced","Local only"],"Replacing keeps Notion-synced favorites and swaps in the saved local ones")
        precondition(other.sites.values.first{$0.profileID == profile}?.zoom == 1.5,"Replacing restores site settings for the saved login environment")
        let restoredIcon=other.session.workspaces[0].iconFile
        precondition(restoredIcon.map{FileManager.default.fileExists(atPath:other.directory.appendingPathComponent("Icons").appendingPathComponent($0).path)} == true,"Replacing restores the app tab image from the attachment")
        await fixture.dropFiles()
        let withoutImages=try await manager.readSnapshot(pageID)
        precondition(manager.missingIcons == 1 && withoutImages.icons.isEmpty && withoutImages.session.workspaces[0].name == "After","An image that cannot be downloaded does not block the restore")
        // Rows written by earlier versions keep the whole snapshot in the property.
        var legacyBackup=snapshot;legacyBackup.preferences=nil;legacyBackup.icons=[:];legacyBackup.session.favorites=nil
        for i in legacyBackup.session.workspaces.indices {legacyBackup.session.workspaces[i].pages=Array(legacyBackup.session.workspaces[i].pages.prefix(1));legacyBackup.session.workspaces[i].selectedPageID=legacyBackup.session.workspaces[i].pages[0].id}
        legacyBackup.session.splitWorkspaceID=nil;legacyBackup.session.splitPageID=nil
        let legacyText=String(data:try JSONEncoder().encode(legacyBackup),encoding:.utf8)!
        let legacyID=UUID().uuidString.lowercased()
        await fixture.setRow(legacyID,["id":legacyID,"parent":["data_source_id":fixture.source],"properties":["Snapshot":["type":"rich_text","rich_text":NotionLibrary.pieces(legacyText).flatMap{NotionLibrary.text($0)}]]])
        let legacy=try await manager.readSnapshot(legacyID)
        precondition(legacy.session.workspaces[0].name == "After" && legacy.preferences == nil,"Snapshots saved by earlier versions still restore")
        print("PASS Notion tab snapshots: over 160KB, attached images, interrupted saves, cleanup, cross-Mac replace, legacy rows")
    }
}
