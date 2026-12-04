import AppKit
import WebKit
import SwiftUI
import WorkspaceCore

@MainActor enum BrowserChecks {
    enum Failure: Error { case check(String) }
    static func run() async -> Int32 {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-browser-checks-" + UUID().uuidString)
        var profiles: [UUID] = []
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            func expect(_ value: Bool, _ name: String) throws {
                guard value else { throw Failure.check(name) }
                print("PASS " + name)
            }
            try expect(BrowserAddress.searchOrURL(" example.com/path ")?.absoluteString == "https://example.com/path", "New tab recognizes bare domain URLs")
            try expect(BrowserAddress.searchOrURL("http://localhost:48761/test")?.absoluteString == "http://localhost:48761/test", "New tab preserves explicit URL schemes and ports")
            for query in ["Notion", "日本語 検索", "a+b & c"] {
                let result=BrowserAddress.searchOrURL(query)!
                try expect(result.host == "www.google.com" && URLComponents(url:result,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == query, "New tab encodes search: " + query)
            }
            try expect(BrowserAddress.searchOrURL("  ") == nil && BrowserAddress.searchOrURL("file:///etc/passwd") == nil && BrowserAddress.searchOrURL("https://user:pass@example.com") == nil,"New tab rejects empty input and unsupported explicit URLs")
            var hintHold=WorkspaceShortcutHold()
            let hintFlags:[NSEvent.ModifierFlags]=[.command,[.control,.option]]
            _=hintHold.consume(.flagsChanged,flags:.command,time:10,allowed:hintFlags)
            try expect(!hintHold.ready(at:10.2) && hintHold.ready(at:10.5),"Workspace hints appear only after a deliberate modifier hold")
            _=hintHold.consume(.keyDown,flags:.command,time:10.6,allowed:hintFlags)
            _=hintHold.consume(.flagsChanged,flags:.command,time:11,allowed:hintFlags)
            try expect(!hintHold.ready(at:12),"Typing a Command chord suppresses hints until modifiers are released")
            _=hintHold.consume(.flagsChanged,flags:[],time:12,allowed:hintFlags)
            _=hintHold.consume(.flagsChanged,flags:[.control,.option],time:13,allowed:hintFlags)
            try expect(hintHold.ready(at:13.5),"Workspace hints follow the configured modifier combination")
            _=hintHold.consume(.flagsChanged,flags:.control,time:14,allowed:hintFlags)
            try expect(!hintHold.ready(at:15),"Releasing part of a shortcut combination hides workspace hints")
            _=hintHold.consume(.flagsChanged,flags:[],time:16,allowed:hintFlags)
            _=hintHold.consume(.flagsChanged,flags:[.command,.shift],time:17,allowed:hintFlags)
            try expect(!hintHold.ready(at:18),"Unconfigured modifier combinations do not show misleading hints")
            _=hintHold.consume(.flagsChanged,flags:.command,time:19,allowed:hintFlags)
            _=hintHold.consume(.scrollWheel,flags:.command,time:19.2,allowed:hintFlags)
            try expect(!hintHold.ready(at:20),"Scrolling cancels a pending workspace hint without consuming the event")
            try await WorkspaceShortcutHintChecks.run()
            let capturedSource=PageReference(workspaceID:UUID(),pageID:UUID())
            var menuSelections:[(String,PageReference)]=[]
            let creationMenu=NotionCreationMenu(source:capturedSource) {menuSelections.append(($0,$1))}
            try expect(NotionCreationMenu.choices.map{$0.id} == ["notionPage","notionChat"],"Creation picker offers a new page on the left and a new chat on the right")
            let sheetCounts=ShortcutCheatSheet.columns().map(\.count)
            try expect(sheetCounts.count == 3 && sheetCounts.allSatisfy{$0 > 0},"The shortcut list fills its three columns")
            try expect(Set(ShortcutCheatSheet.groups.flatMap(\.ids)).isSubset(of:Set(ShortcutPreferences.actions.map(\.id))),"Every listed shortcut is a real action")
            try expect(ShortcutCheatSheet.move((0,0),keyCode:125,counts:[2,3,1]) == (0,1) && ShortcutCheatSheet.move((0,1),keyCode:125,counts:[2,3,1]) == (1,0),"Down walks a column and then moves to the next")
            try expect(ShortcutCheatSheet.move((0,0),keyCode:126,counts:[2,3,1]) == (2,0) && ShortcutCheatSheet.move((2,0),keyCode:125,counts:[2,3,1]) == (0,0),"Up and down wrap around the list")
            try expect(ShortcutCheatSheet.move((1,2),keyCode:124,counts:[2,3,1]) == (2,0) && ShortcutCheatSheet.move((1,2),keyCode:123,counts:[2,3,1]) == (0,1),"Left and right keep the row where the column allows")
            try expect(ShortcutCheatSheet.move((0,0),keyCode:124,counts:[2,0,1]) == (2,0),"An empty column is skipped")
            creationMenu.highlight(1)
            try expect(creationMenu.selectedIndex == 1,"Creation picker moves its selection independently of creation")
            let popupFrame=NotionCreationMenu.frame(centeredIn:NSRect(x:700,y:0,width:500,height:300),inside:NSRect(x:0,y:0,width:1000,height:800))
            try expect(popupFrame.minY >= 8 && popupFrame.maxX <= 992 && abs(NotionCreationMenu.frame(centeredIn:NSRect(x:0,y:0,width:1000,height:800),inside:NSRect(x:0,y:0,width:1000,height:800)).midX-500)<1,"Creation picker centers on the window and stays within screen edges")
            creationMenu.select(1);creationMenu.select(1)
            try await wait {!menuSelections.isEmpty}
            try expect(menuSelections.count == 1 && menuSelections[0].0 == "notionChat" && menuSelections[0].1 == capturedSource,"Creation picker dispatches once to the captured source after dismissal")
            func pickerKey(_ code:UInt16,_ text:String,flags:NSEvent.ModifierFlags=[])->NSEvent {
                NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
            }
            let keyboardPicker=NotionCreationMenu(source:capturedSource) {menuSelections.append(($0,$1))}
            try expect(keyboardPicker.handleKey(pickerKey(125,"")) && keyboardPicker.selectedIndex == 1 && keyboardPicker.handleKey(pickerKey(126,"")) && keyboardPicker.selectedIndex == 0,"Picker Down and Up move between page and chat without executing")
            try expect(!keyboardPicker.handleKey(pickerKey(19,"2",flags:.command)),"Picker ignores modified digit shortcuts")
            try expect(!keyboardPicker.handleKey(pickerKey(20,"3")),"Picker ignores digits past its two choices")
            try expect(keyboardPicker.handleKey(pickerKey(124,"")),"Picker Right opens its choice without Return")
            try await wait {menuSelections.count == 2}
            try expect(menuSelections.last?.0 == "notionChat","Choosing right opens a new chat")
            let leftPicker=NotionCreationMenu(source:capturedSource) {menuSelections.append(($0,$1))}
            try expect(leftPicker.handleKey(pickerKey(123,"")),"Picker Left opens its choice without Return")
            try await wait {menuSelections.count == 3}
            try expect(menuSelections.last?.0 == "notionPage","Choosing left opens a new page")
            let returnPicker=NotionCreationMenu(source:capturedSource) {menuSelections.append(($0,$1))}
            try expect(returnPicker.handleKey(pickerKey(48,"\t")) && returnPicker.handleKey(pickerKey(36,"\r")),"Picker Return creates the highlighted choice")
            try await wait {menuSelections.count == 4}
            let cancelledPicker=NotionCreationMenu(source:capturedSource) {menuSelections.append(($0,$1))}
            try expect(cancelledPicker.handleKey(pickerKey(53,"\u{1b}")),"Picker consumes Escape")
            cancelledPicker.select(0)
            try expect(menuSelections.count == 4,"Dismissed picker cannot execute a stale action")
            let oldPreviews=root.appendingPathComponent("PagePreviews")
            try FileManager.default.createDirectory(at:oldPreviews,withIntermediateDirectories:true)
            try Data("obsolete image".utf8).write(to:oldPreviews.appendingPathComponent("old.preview"))
            let preserved=root.appendingPathComponent("preserve-login-and-tabs.txt")
            try Data("keep".utf8).write(to:preserved)
            let escapeWindow = EscapeCheckWindow(contentRect:.zero,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
            escapeWindow.isReleasedWhenClosed=false
            escapeWindow.cancelOperation(nil)
            func escapeEvent()->NSEvent {
                NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:escapeWindow.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
            }
            let escape=escapeEvent()
            escapeWindow.keyDown(with:escape)
            try expect(escapeWindow.fullscreenRequests == 0,"Unhandled Escape never requests fullscreen exit")
            let escapeResponder=EscapeCheckResponder(frame:.zero)
            escapeWindow.contentView=escapeResponder
            escapeWindow.makeFirstResponder(escapeResponder)
            escapeWindow.sendEvent(escape)
            try expect(escapeResponder.received == 1 && escapeWindow.fullscreenRequests == 0,"Window dispatch delivers Escape to focused content exactly once")
            try expect(escapeWindow.performKeyEquivalent(with:escape) && escapeResponder.received == 1,"Re-sent Escape is consumed without delivering it to content twice")
            escapeResponder.forwardToWindow=true
            escapeWindow.sendEvent(escapeEvent())
            try expect(escapeResponder.received == 2 && escapeWindow.fullscreenRequests == 0,"Unhandled responder Escape stops at the window boundary")
            let escapeApplication=NSApp as! BrowserApplication
            let resentEscape=escapeEvent()
            try expect(escapeApplication.routeEscape(resentEscape) && escapeResponder.received == 3,"Application entry point routes Escape before AppKit fullscreen handling")
            try expect(escapeApplication.routeEscape(resentEscape) && escapeResponder.received == 3,"WebKit asynchronous resend is consumed at the application entry point")
            escapeApplication.escapeAction={true}
            let panelEscape=escapeEvent()
            try expect(escapeApplication.routeEscape(panelEscape) && escapeResponder.received == 3,"Closing a popover consumes Escape before it reaches the page")
            escapeApplication.escapeAction=nil
            try expect(escapeApplication.routeEscape(panelEscape) && escapeResponder.received == 3,"A consumed panel Escape cannot reach the page on resend")
            escapeResponder.requestFullscreen=true
            escapeWindow.sendEvent(escapeEvent())
            try expect(escapeWindow.fullscreenRequests == 0,"A focused responder cannot toggle fullscreen while handling Escape")
            escapeWindow.toggleFullScreen(nil)
            try expect(escapeWindow.fullscreenRequests == 1,"Explicit fullscreen commands remain available")
            let nativeTab = WorkspaceTab(bundleID: "notion.dev.id", windowTitle: "Same", name: "Dev workspace", emoji: "🌙", color: "#123456")
            let native = SavedState(groups:[WorkspaceGroup(tabs:[nativeTab,WorkspaceTab(bundleID:"notion.id",windowTitle:"Same")])])
            let migrated = BrowserSession.migrate(native)
            try expect(migrated.workspaces.count == 2 && migrated.workspaces[0].name == nativeTab.name && migrated.workspaces[0].emoji == nativeTab.emoji && migrated.workspaces[0].color == nativeTab.color, "Migration preserves customization and duplicate app tabs")
            try expect(migrated.workspaces[0].profileID != migrated.workspaces[1].profileID && migrated.workspaces[0].homeURL == "https://app.dev.notion.com", "Migration creates separate profiles and dev home")
            try expect(BrowserAddress.url("javascript:alert(1)") == nil && BrowserAddress.url("https://user:secret@example.com") == nil, "Reject non-web URLs and embedded credentials")
            try expect(!BrowserAddress.isNotion(URL(string:"https://app.notion.com.evil.test")!) && BrowserAddress.isNotion(URL(string:"https://app.dev.notion.com")!), "CSS host matching is exact")
            try expect(!BrowserAddress.savedURL(URL(string:"https://example.test/callback?code=secret&x=1#access_token=secret")!).contains("secret"), "Auth callback tokens are omitted from saved URLs")
            var routingA=BrowserWorkspace(name:"Production",profileID:UUID(),url:"https://app.notion.com/p/acme/11111111111111111111111111111111")
            routingA.notionSpaceID="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";routingA.notionAutoRoute=true
            var routingB=BrowserWorkspace(name:"Development",profileID:UUID(),url:"https://app.dev.notion.com/p/acme/11111111111111111111111111111111")
            routingB.notionSpaceID=routingA.notionSpaceID;routingB.notionAutoRoute=true
            let prodURL=URL(string:routingA.homeURL)!,devURL=URL(string:routingB.homeURL)!
            try expect(NotionWorkspace.target(url:prodURL,detectedID:nil,workspaces:[routingA,routingB]) == routingA.id && NotionWorkspace.target(url:devURL,detectedID:routingB.notionSpaceID,workspaces:[routingA,routingB]) == routingB.id, "Notion routing separates production and development")
            var duplicate=routingA;duplicate.id=UUID()
            try expect(NotionWorkspace.target(url:prodURL,detectedID:routingA.notionSpaceID,workspaces:[routingA,duplicate]) == nil && NotionWorkspace.target(url:prodURL,detectedID:"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",workspaces:[routingA]) == nil, "Ambiguous or conflicting Notion identity never routes")
            try expect(NotionWorkspace.target(url:URL(string:"https://app.notion.com/11111111111111111111111111111111")!,detectedID:nil,workspaces:[routingA]) == nil && NotionWorkspace.target(url:URL(string:"https://app.notion.com.evil.test/p/acme/11111111111111111111111111111111")!,detectedID:nil,workspaces:[routingA]) == nil, "Page IDs and lookalike hosts are not workspace evidence")
            let store = BrowserStore(directory:root)
            try expect(!FileManager.default.fileExists(atPath:oldPreviews.path) && (try Data(contentsOf:preserved)) == Data("keep".utf8),"Startup removes legacy screenshots without deleting adjacent session data")
            store.session = BrowserSession()
            let a = store.addWorkspace(name:"Alpha",url:"http://127.0.0.1:48761/")
            let b = store.addWorkspace(name:"Beta",url:"http://127.0.0.1:48761/")
            let wa = store.workspace(a)!, wb = store.workspace(b)!
            let start=store.addPage(to:a,startPage:true)!
            let startRef=PageReference(workspaceID:a,pageID:start.pageID)
            try expect(store.page(startRef)?.isStartPage == true && start.webView.url == nil && !start.webView.isLoading,"New tab starts without loading a website")
            let savedStart=try JSONDecoder().decode(BrowserSession.self,from:JSONEncoder().encode(store.session)).validated()
            try expect(savedStart.workspaces.first(where:{$0.id == a})?.pages.first(where:{$0.id == start.pageID})?.isStartPage == true,"Start page survives session restoration")
            start.navigate("http://127.0.0.1:48761/")
            try expect(store.page(startRef)?.isStartPage != true && store.page(startRef)?.url == "http://127.0.0.1:48761/","Submitting new tab replaces the start page in place")
            store.closePage(start.pageID,in:a)

            profiles = store.session.profiles.map(\.id)
            let da = store.dataStore(wa.profileID), db = store.dataStore(wb.profileID)
            let cookie = HTTPCookie(properties:[.domain:"127.0.0.1",.path:"/",.name:"workspace_test",.value:"alpha",.expires:Date().addingTimeInterval(3600)])!
            await da.httpCookieStore.setCookie(cookie)
            let ca = await da.httpCookieStore.allCookies(), cb = await db.httpCookieStore.allCookies()
            try expect(ca.contains{$0.name == "workspace_test" && $0.value == "alpha"} && !cb.contains{$0.name == "workspace_test"}, "WebKit profile cookies are isolated")
            let same = WKWebsiteDataStore(forIdentifier:wa.profileID)
            let sameCookies = await same.httpCookieStore.allCookies()
            try expect(sameCookies.contains{$0.name == "workspace_test" && $0.value == "alpha"}, "Persistent profile identifier reopens the same cookie store")
            let ea = store.engine(a,wa.pages[0].id)!, eb = store.engine(b,wb.pages[0].id)!
            try await wait { ea.webView.url?.host == "127.0.0.1" && !ea.webView.isLoading && !eb.webView.isLoading }
            try expect(ea.failure == nil && eb.failure == nil, "Both browser environments load the local fixture")
            for route in ["gateway-timeout","server-unavailable"] {
                let failed=store.addPage(to:a,url:"http://127.0.0.1:48761/"+route)!
                try await wait {failed.failure != nil && !failed.webView.isLoading}
                let expected=route == "gateway-timeout" ? 504:503
                try expect(failed.lastHTTPStatus == expected && failed.failure?.contains("HTTP \(expected)") == true && failed.loadingState == .failed,"Main-frame HTTP \(expected) shows a persistent retryable failure rather than a successful page [status=\(failed.lastHTTPStatus ?? 0), state=\(failed.loadingState), error=\(failed.failure ?? "none")]")
                store.closePage(failed.pageID,in:a)
            }
            let retry=store.addPage(to:a,url:"http://127.0.0.1:48761/startup-retry")!
            try await wait {retry.lastHTTPStatus == 504 && retry.failure != nil && !retry.webView.isLoading}
            let serverFailedStarts=retry.navigationStarts
            store.connectionChanged(online:false);store.connectionChanged(online:true)
            try expect(retry.navigationStarts == serverFailedStarts && retry.loadingState == .failed,"A server timeout never triggers an automatic reload loop")
            retry.retryLoading()
            try await wait {retry.lastHTTPStatus == 200 && retry.failure == nil && !retry.webView.isLoading && retry.loadingState == .none}
            try expect(retry.webView.url?.path == "/startup-retry","Explicit retry recovers from HTTP 504 at the original URL")
            store.closePage(retry.pageID,in:a)
            let partial=store.addPage(to:a,url:"http://127.0.0.1:48761/failed-resource")!
            try await wait {partial.lastHTTPStatus == 200 && !partial.webView.isLoading && partial.loadingState == .none}
            try expect(partial.failure == nil,"A failed image subresource does not replace a usable main page with a server error")
            store.closePage(partial.pageID,in:a)
            let faviconPage=BrowserAddress.savedURL(ea.webView.url!)
            try await wait {store.faviconCache.image(profile:ea.profileID,pageURL:faviconPage) != nil}
            try expect(store.faviconCache.image(profile:UUID(),pageURL:faviconPage) == nil,"Declared site favicon loads without sharing the login profile cache")
            let cachedIcon=store.faviconCache.image(profile:ea.profileID,pageURL:faviconPage)
            try expect(cachedIcon === store.faviconCache.image(profile:ea.profileID,pageURL:faviconPage),"Favicon rendering reuses its decoded image")
            await store.faviconCache.load(profile:ea.profileID,pageURL:faviconPage)
            let reopenedIcons=FaviconCache(directory:root)
            await reopenedIcons.load(profile:ea.profileID,pageURL:faviconPage)
            try expect(reopenedIcons.image(profile:ea.profileID,pageURL:faviconPage) != nil,"Favicon disk cache survives reopening")
            try expect(FaviconCache.fallback("https://example.test:8443/page?x=1#anchor")?.absoluteString == "https://example.test:8443/favicon.ico" && FaviconCache.fallback("about:blank") == nil,"Favicon fallback preserves the origin and excludes page queries")
            let iconBytes=NSBitmapImageRep(data:cachedIcon!.tiffRepresentation!)!.representation(using:.png,properties:[:])!
            let importedTabIcon=try store.importTabIcon("test.png",from:["test.png":iconBytes])
            var customPage=store.workspace(a)!.pages[0]
            customPage.tabIconFile=importedTabIcon
            store.updateBrowserTab(customPage,in:a)
            let savedSession=try JSONDecoder().decode(BrowserSession.self,from:JSONEncoder().encode(store.session))
            try expect(savedSession.workspaces.first(where:{$0.id == a})?.pages[0].tabIconFile == importedTabIcon && importedTabIcon != nil,"Browser tab image survives session serialization")
            try expect(store.iconCache.image(directory:store.directory,name:importedTabIcon!) != nil,"Imported browser tab image renders from the local copy")
            let rejectedTabIcon=try store.importTabIcon("broken",from:["broken":Data("bad image".utf8)])
            try expect(rejectedTabIcon == nil,"Invalid browser tab image is rejected")
            let tabImageBackup=try NotionLibrary.tabBackup(store:store,includePages:true)
            try expect(tabImageBackup.icons[importedTabIcon!] != nil,"Notion tab backup includes custom browser tab images")
            let restoredTabImage=try store.importTabIcon(importedTabIcon,from:tabImageBackup.icons)
            try expect(restoredTabImage != nil && store.iconCache.image(directory:store.directory,name:restoredTabImage!) != nil,"Browser tab image restores from backup")
            customPage.tabIconFile=nil
            store.updateBrowserTab(customPage,in:a)
            try expect(store.workspace(a)!.pages[0].tabIconFile == nil,"Browser tab image can be cleared to restore the default icon")
            let catalog=PresetIcons.shared
            try expect(catalog.icons.count == 885 && catalog.image("folder") != nil && catalog.image("../folder") == nil,"Bundled Notion presets load offline and reject unknown asset names")
            try expect(catalog.filtered(query:"フォルダー",category:"").contains{$0.id == "folder"} && catalog.filtered(query:"",category:"people").allSatisfy{$0.category == "people"},"Preset search supports Japanese terms and category filtering")
            let template=store.saveIcon(catalog.image("star")!,template:true)!
            try expect(store.iconCache.image(directory:root,name:template)?.isTemplate == true,"Preset icons retain template rendering after local persistence")
            for size in [NSSize(width:128,height:64),NSSize(width:64,height:128)] {
                let source = NSImage(size:size,flipped:false) { rect in
                    NSColor.systemRed.setFill()
                    rect.fill()
                    return true
                }
                let avatar = store.saveIcon(source,paddingToSquare:false).flatMap {store.iconCache.image(directory:root,name:$0)}
                let tabIcon = store.saveIcon(source).flatMap {store.iconCache.image(directory:root,name:$0)}
                try expect(avatar?.size == size && tabIcon?.size == NSSize(width:128,height:128),
                           "Chat image imports keep their \(Int(size.width)) by \(Int(size.height)) aspect while tab icons keep their square canvas")
            }
            let groupIcon=BrowserTabGroup(name:"Preset group",iconFile:template)
            try expect(store.saveTabGroup(groupIcon,in:a),"Group editor saves its selected icon")
            let groupSession=try JSONDecoder().decode(BrowserSession.self,from:JSONEncoder().encode(store.session))
            try expect(groupSession.workspaces.first{$0.id == a}?.resolvedTabGroups.first{$0.id == groupIcon.id}?.iconFile == template,"Group icon survives session serialization")
            let groupBackup=try NotionLibrary.tabBackup(store:store,includePages:false)
            let importedGroupIcon=try store.importTabIcon(template,from:groupBackup.icons)
            try expect(groupBackup.icons[template] != nil && importedGroupIcon != nil && store.iconCache.image(directory:root,name:importedGroupIcon!)?.isTemplate == true,"Group presets survive compact Notion backup and import with their tint behavior")
            store.removeTabGroup(groupIcon.id,in:a)
            let retryIcons=FaviconCache(directory:root.appendingPathComponent("retry-icons"))
            let retryPage="http://127.0.0.1:48761/retry"
            let retrySource="http://127.0.0.1:48761/flaky-icon.png"
            await retryIcons.load(profile:ea.profileID,pageURL:retryPage,declared:retrySource)
            try expect(retryIcons.image(profile:ea.profileID,pageURL:retryPage) == nil,"Unavailable favicon falls back without an invalid image")
            await retryIcons.load(profile:ea.profileID,pageURL:retryPage,declared:retrySource)
            try expect(retryIcons.image(profile:ea.profileID,pageURL:retryPage) != nil,"Favicon discovery recovers after an earlier network failure")
            _ = try await ea.webView.evaluateJavaScript("localStorage.setItem('environment','alpha')")
            let otherStorage = try await eb.webView.evaluateJavaScript("localStorage.getItem('environment') === null") as? Bool
            try expect(otherStorage == true, "Local storage is isolated between profiles")
            let navigationCount=ea.navigationStarts
            _ = try await ea.webView.evaluateJavaScript("window.tabStateSentinel=42")
            store.selectWorkspace(b);store.selectWorkspace(a)
            store.selectPage(wa.pages[0].id,in:a)
            let sentinel=try await ea.webView.evaluateJavaScript("window.tabStateSentinel") as? Int
            try expect(store.engine(a,wa.pages[0].id) === ea && sentinel == 42 && ea.navigationStarts == navigationCount,"Live tab switching preserves engine, JS state and navigation count")
            try await LocalizationChecks.run(store:store,engine:ea)
            let restoredEngine=BrowserEngine(store:store,workspace:wb,page:store.page(PageReference(workspaceID:b,pageID:eb.pageID))!)
            try expect(restoredEngine.loadingState == .loading,"Restored pages begin with a transient loading placeholder")
            restoredEngine.dispose()
            let beforeRecovery=eb.navigationStarts
            eb.webViewWebContentProcessDidTerminate(eb.webView)
            try expect(eb.needsRestore && eb.loadingState == .failed,"Inactive terminated page waits for recovery without retaining an image")
            eb.prepareForDisplay()
            try await wait {eb.loadingState == .none && !eb.needsRestore}
            try expect(eb.navigationStarts == beforeRecovery+1,"Recovery replaces the skeleton only after live content is ready")
            eb.prepareForDisplay()
            try expect(eb.navigationStarts == beforeRecovery+1,"Displaying recovered content does not reload again")
            let delayed=store.addPage(to:a,url:"http://127.0.0.1:48761/skeleton-delayed")!
            try expect(delayed.loadingState == .loading,"Cold navigation immediately shows the loading skeleton")
            try await wait {delayed.loadingState == .none && delayed.webView.title == "Skeleton ready"}
            let readyText=try await delayed.webView.evaluateJavaScript("document.body.innerText") as? String
            try expect(readyText?.contains("Ready content") == true,"A delayed SPA keeps its skeleton until actual content appears")
            delayed.navigate("http://127.0.0.1:48761/native-skeleton")
            try await wait {delayed.nativeLoadingPlaceholderVisible}
            try expect(delayed.loadingState == .loading,"The site's own skeleton takes over while the loading pill remains")
            try await wait {delayed.loadingState == .none}
            try expect(!delayed.nativeLoadingPlaceholderVisible,"Native skeleton handoff ends when the real content becomes ready")
            delayed.navigate("http://127.0.0.1:48762/unavailable")
            try await wait {delayed.loadingState == .failed}
            try expect(delayed.failure != nil,"Navigation failures replace shimmer with an explicit retry state")
            let failedStarts=delayed.navigationStarts
            delayed.retryLoading()
            try await wait {delayed.navigationStarts>failedStarts && delayed.loadingState == .failed}
            try expect(delayed.failedURL?.port == 48762,"Retry targets the failed destination instead of the previously displayed page")
            delayed.navigate("http://127.0.0.1:48761/")
            try await wait {delayed.loadingState == .none}
            try expect(delayed.failure == nil,"Successful retry removes the failure state and skeleton")
            delayed.slowLoadDelay=0.25
            delayed.navigate("http://127.0.0.1:48761/stalled-navigation")
            try await wait {delayed.slowLoadRetryAvailable}
            try expect(delayed.lastHTTPStatus == nil,"Retry becomes available before the stalled server sends response headers")
            delayed.retrySlowLoad()
            try await wait {delayed.webView.title == "Retry destination" && delayed.loadingState == .none}
            try expect(!delayed.slowLoadRetryAvailable && delayed.failure == nil,"Retry opens the pending destination and clears the slow-load warning")
            delayed.navigate("http://127.0.0.1:48761/skeleton-slow")
            delayed.stopLoading()
            try await Task.sleep(for:.milliseconds(200))
            try expect(delayed.loadingState == .none,"Stopping navigation also stops the skeleton")
            store.closePage(delayed.pageID,in:a)
            try expect(!FileManager.default.fileExists(atPath:oldPreviews.path),"Navigation and recovery never recreate screenshot storage")
            let routeFixture="LRU:KeyValueStore2:"
            _ = try await ea.webView.evaluateJavaScript("localStorage.setItem('\(routeFixture)lastVisitedRoute',JSON.stringify({value:{name:'page',blockId:'11111111-1111-1111-1111-111111111111'}}));localStorage.setItem('\(routeFixture)lastVisitedRouteSpaceId',JSON.stringify({value:'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'}))")
            let detection=NotionWorkspace.detectionScript.replacingOccurrences(of:"location.protocol",with:"'https:'").replacingOccurrences(of:"location.hostname",with:"'app.notion.com'").replacingOccurrences(of:"location.pathname",with:"'/p/acme/11111111111111111111111111111111'")
            let detected=try await ea.webView.evaluateJavaScript(detection) as? [String:String]
            try expect(detected?["spaceID"] == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "Notion metadata detector accepts the exact current page only")
            let stale=try await ea.webView.evaluateJavaScript(detection.replacingOccurrences(of:"/p/acme/11111111111111111111111111111111",with:"/p/acme/22222222222222222222222222222222"))
            try expect(stale is NSNull, "Stale Notion last-visited metadata is rejected")
            let before = store.workspace(a)!.pages.count
            _ = try await ea.webView.evaluateJavaScript("window.open('/child','_blank'); true")
            try await wait { store.workspace(a)!.pages.count == before + 1 }
            let childPage = store.workspace(a)!.pages.last!
            let child = store.engine(a,childPage.id)!
            try await wait { !child.webView.isLoading && child.webView.url?.path == "/child" }
            let childStorage = try await child.webView.evaluateJavaScript("localStorage.getItem('environment')") as? String
            try expect(child.profileID == wa.profileID && childStorage == "alpha", "Popup stays in its parent app tab and inherits its profile")
            store.selectWorkspace(a);store.selectPage(wa.pages[0].id,in:a)
            store.setSplit(PageReference(workspaceID:b,pageID:wb.pages[0].id))
            try expect(store.split?.workspaceID == b && ea.profileID != eb.profileID, "Split View keeps separate profile ownership")
            store.swapSplit()
            try expect(store.selected?.id == b && store.split?.workspaceID == a, "Split panes can swap without profile reassignment")
            store.focusedPage=store.split
            let pasteboard=NSPasteboard.withUniqueName()
            store.copyPageURL(to:pasteboard)
            try expect(store.commandPage == store.split && pasteboard.string(forType:.string) == ea.webView.url?.absoluteString && store.notice == "URLをコピーしました", "Copy URL targets the focused split pane and posts a nonmodal notice")
            pasteboard.releaseGlobally()
            let offHostScript = BrowserStyle.script(hex:"#123456",enabled:true,strength:0.3)
            _ = try await ea.webView.evaluateJavaScript(offHostScript)
            let absent = try await ea.webView.evaluateJavaScript("document.getElementById('workspace-tabs-sidebar-theme') === null") as? Bool
            try expect(absent == true, "CSS is not injected on other hosts")
            let simulated = offHostScript.replacingOccurrences(of:"location.protocol",with:"'https:'").replacingOccurrences(of:"location.hostname",with:"'app.notion.com'")
            _ = try await ea.webView.evaluateJavaScript(simulated)
            let exists = try await ea.webView.evaluateJavaScript("!!document.getElementById('workspace-tabs-sidebar-theme')") as? Bool
            try expect(exists == true, "Notion style creates a scoped stylesheet on an allowed host")
            // Match ConsoleContainer / BaseSidebar, including the opaque account footer.
            _ = try await ea.webView.evaluateJavaScript("""
            const consoleFixture=document.createElement('div');consoleFixture.id='console-style-fixture';
            consoleFixture.dataset.testid='settings-console-container';
            consoleFixture.innerHTML='<div id="console-left"><div id="console-sidebar" style="background:var(--c-bacSec, rgb(238,238,238))"><button aria-current="page" style="background:rgb(100,110,120)">General</button><div><div id="console-account" style="background:var(--c-bacSec, rgb(238,238,238))">Account</div></div></div></div><div id="organization-console-content" style="background:rgb(250,250,250)">Content</div>';
            document.body.appendChild(consoleFixture); null;
            """)
            let consoleStyled=try await ea.webView.evaluateJavaScript("""
            (()=>{const bg=id=>getComputedStyle(document.getElementById(id)).backgroundColor;
            const sidebar=getComputedStyle(document.querySelector('.notion-sidebar-container')).backgroundColor;
            return bg('console-left')===sidebar && bg('console-sidebar')===sidebar && bg('console-account')===sidebar
              && bg('organization-console-content')==='rgb(250, 250, 250)'
              && getComputedStyle(document.querySelector('#console-sidebar button')).backgroundColor==='rgb(100, 110, 120)'})()
            """) as? Bool
            try expect(consoleStyled == true,"Organization console sidebar and footer are tinted without changing content or selected controls")
            _ = try await ea.webView.evaluateJavaScript("document.body.classList.add('dark')")
            let darkConsole=try await ea.webView.evaluateJavaScript("getComputedStyle(document.getElementById('console-sidebar')).backgroundColor === getComputedStyle(document.querySelector('.notion-sidebar-container')).backgroundColor") as? Bool
            try expect(darkConsole == true,"Organization console tint follows the same dark theme as the normal sidebar")
            _ = try await ea.webView.evaluateJavaScript("document.body.classList.remove('dark')")
            _ = try await ea.webView.evaluateJavaScript(BrowserStyle.script(hex:"#123456",enabled:false,strength:0.3))
            let removed = try await ea.webView.evaluateJavaScript("document.getElementById('workspace-tabs-sidebar-theme') === null") as? Bool
            try expect(removed == true, "CSS toggle removes the injected stylesheet immediately")
            let consoleReset=try await ea.webView.evaluateJavaScript("getComputedStyle(document.getElementById('console-account')).backgroundColor === 'rgb(238, 238, 238)'") as? Bool
            try expect(consoleReset == true,"Disabling tint restores the organization console background token")
            _ = try await ea.webView.evaluateJavaScript("document.getElementById('console-style-fixture').remove()")

            let testWindow = NSWindow(contentRect:NSRect(x:100,y:100,width:1100,height:700),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
            testWindow.contentView = NSHostingView(rootView:BrowserRoot(store:store))
            testWindow.contentView?.layoutSubtreeIfNeeded()
            try await wait { testWindow.contentView?.layoutSubtreeIfNeeded(); return ea.webView.frame.width > 250 && ea.webView.frame.height > 200 && eb.webView.frame.width > 250 && eb.webView.frame.height > 200 }
            try expect(ea.webView.superview !== eb.webView.superview, "Split View mounts both live WebViews in distinct visible-sized panes")
            testWindow.orderOut(nil)
            // Exercise native event handlers in an offscreen test window; no OS input injection.
            let dragRoot=NSView(frame:NSRect(x:0,y:0,width:600,height:200))
            let dragSource=TabDragHandle.Handle(frame:NSRect(x:0,y:0,width:100,height:40))
            let dragTarget=TabDragHandle.Handle(frame:NSRect(x:200,y:0,width:100,height:40))
            dragRoot.addSubview(dragSource);dragRoot.addSubview(dragTarget);testWindow.contentView=dragRoot
            let dragID=UUID();dragSource.payload=TabDragPayload(workspaceID:a,pageID:dragID)
            var dropped:UUID?,afterDrop=false,clicks=0
            dragSource.click={clicks += 1}
            dragTarget.drop={payload,after in dropped=payload.pageID;afterDrop=after}
            func mouse(_ type:NSEvent.EventType,_ x:CGFloat,_ y:CGFloat)->NSEvent {
                NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:y),modifierFlags:[],timestamp:0,windowNumber:testWindow.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            dragSource.mouseDown(with:mouse(.leftMouseDown,20,20))
            dragSource.mouseDragged(with:mouse(.leftMouseDragged,280,20))
            dragSource.mouseUp(with:mouse(.leftMouseUp,280,20))
            try expect(dropped == dragID && afterDrop && clicks == 0,"Native drag routes to the target after midpoint without selecting the source")
            dropped=nil
            dragSource.mouseDown(with:mouse(.leftMouseDown,20,20))
            dragSource.mouseDragged(with:mouse(.leftMouseDragged,220,20))
            dragSource.mouseUp(with:mouse(.leftMouseUp,220,20))
            try expect(dropped == dragID && !afterDrop,"Native drag can insert before the target midpoint")
            dragSource.mouseDown(with:mouse(.leftMouseDown,20,20))
            dragSource.mouseUp(with:mouse(.leftMouseUp,20,20))
            try expect(clicks == 1,"Native tab click remains distinct from reorder")
            testWindow.contentView = nil
            var favorite = FavoriteLink(title:"Alpha home",url:"http://127.0.0.1:48761/",workspaceID:a)
            favorite.emoji="⭐";favorite.category="Work";favorite.pinned=true
            try expect(store.saveFavorite(favorite), "Favorite saves title, icon, category and destination")
            let countA = store.workspace(a)!.pages.count, countB = store.workspace(b)!.pages.count
            try expect(store.openFavorite(favorite) && store.selected?.id == a && store.workspace(a)!.pages.count == countA && store.workspace(b)!.pages.count == countB, "Favorite reuses URL only in its assigned environment")
            try expect(store.openFavorite(favorite,newTab:true) && store.workspace(a)!.pages.count == countA+1, "Favorite can explicitly open a new browser tab")
            var missing = favorite; missing.workspaceID=UUID()
            let selectedBeforeMissing = store.selected?.id
            try expect(!store.openFavorite(missing) && store.selected?.id == selectedBeforeMissing, "Missing favorite destination never falls back to another environment")
            store.error=nil
            let dataWithoutFavorites = try JSONSerialization.jsonObject(with:JSONEncoder().encode(store.session)) as! [String:Any]
            var legacy=dataWithoutFavorites;legacy.removeValue(forKey:"favorites")
            let decoded=try JSONDecoder().decode(BrowserSession.self,from:JSONSerialization.data(withJSONObject:legacy)).validated()
            try expect(decoded.favorites == nil && decoded.workspaces.count == 2, "Pre-launcher sessions remain readable without favorites")
            var pin=store.workspace(b)!.pages[0];pin.pinned=true;pin.tabEmoji="📌";pin.tabName="Pinned test"
            store.updateBrowserTab(pin,in:b)
            let pinnedCount=store.workspace(b)!.pages.count
            store.closePage(pin.id,in:b)
            try expect(store.workspace(b)!.pages.count == pinnedCount && store.workspace(b)!.pages[0].iconOnly, "Pinned browser tabs default to icons and resist accidental close")
            var later=store.workspace(a)!.pages.last!;later.pinned=true
            store.updateBrowserTab(later,in:a)
            try expect(store.orderedPages(in:a).first?.id == later.id, "Pinned browser tabs appear before unpinned tabs")
            later.pinned=false;store.updateBrowserTab(later,in:a)
            pin.pinnedDisplay="name";store.updateBrowserTab(pin,in:b)
            try expect(!store.workspace(b)!.pages[0].iconOnly && store.workspace(b)!.pages[0].displayTitle == "Pinned test", "Pinned tabs can display their custom name")
            try expect(Palette.ink("#000000") == .white && Palette.ink("#FFFFFF") == .black, "Browser tab foreground switches for dark and light colors")
            try expect(Palette.names.count == 16 && Set(Palette.names).count == 16 && ["gray","blue","violet","rose","amber","green"].allSatisfy(Palette.names.contains), "Color presets add colors without dropping saved names")
            try expect(Set(Palette.names.map{Palette.hex(Palette.color($0))}).count == Palette.names.count && Palette.names.allSatisfy{Palette.displayName($0) != $0}, "Every color preset is distinct and has a name")
            store.snapshot();store.save()
            let loaded = BrowserStore(directory:root)
            try expect(loaded.session.workspaces.map(\.profileID) == store.session.workspaces.map(\.profileID) && loaded.split == store.split, "Session and split ownership survive reload")
            try expect(loaded.workspace(b)?.pages[0].pinned == true && loaded.workspace(b)?.pages[0].tabEmoji == "📌" && loaded.workspace(b)?.pages[0].pinnedDisplay == "name", "Pinned tab presentation survives session reload")
            try expect(loaded.favorites == [favorite], "Favorite metadata and target survive session reload")
            store.deleteFavorite(favorite.id)
            try expect(store.favorites.isEmpty, "Favorite removal leaves browser pages intact")
            store.closePage(childPage.id,in:a);store.reopenPage()
            try expect(store.workspace(a)!.pages.contains{$0.id == childPage.id}, "Closed browser tabs can be reopened in their original environment")
            store.selectWorkspace(b);store.selectPage(wb.pages[0].id,in:b)
            store.setSplit(PageReference(workspaceID:a,pageID:wa.pages[0].id))
            store.selectWorkspace(a);store.selectPage(wa.pages[0].id,in:a)
            testWindow.contentView=NSHostingView(rootView:BrowserRoot(store:store))
            testWindow.contentView?.layoutSubtreeIfNeeded()
            let engineBeforeDetach=store.engine(a,wa.pages[0].id)!
            let pageIDsBeforeDetach=store.workspace(a)!.pages.map(\.id)
            store.detachWorkspace(a,show:false)
            let detached=store.detachedControllers[a]!
            detached.window.contentView?.layoutSubtreeIfNeeded()
            try await wait {detached.window.contentView?.layoutSubtreeIfNeeded();testWindow.contentView?.layoutSubtreeIfNeeded();return engineBeforeDetach.webView.window === detached.window && engineBeforeDetach.webView.frame.width > 250}
            try expect(store.detachedWorkspaceIDs.contains(a) && store.split == nil && store.engine(a,wa.pages[0].id) === engineBeforeDetach && store.workspace(a)!.pages.map(\.id) == pageIDsBeforeDetach, "Detach preserves the live browser, profile and complete page list")
            let closing=childPage.id
            store.selectPage(closing,in:a)
            store.focusedPage=PageReference(workspaceID:a,pageID:closing)
            let stripBeforeClose=store.visibleGroupPages(in:a).map(\.id)
            let leftOfClosing=stripBeforeClose.firstIndex(of:closing).flatMap{$0>0 ? stripBeforeClose[$0-1]:nil}
            store.closePage(closing,in:a)
            try expect(leftOfClosing == nil || store.workspace(a)?.selectedPageID == leftOfClosing, "Closing the current tab selects the tab on its left")
            try expect(store.commandPage?.workspaceID == a && store.commandPage?.pageID == store.workspace(a)?.selectedPageID, "Detached keyboard commands stay in the same app after closing a page")
            store.reopenPage()
            store.reattachWorkspace(a,activate:false)
            try expect(!store.detachedWorkspaceIDs.contains(a) && store.detachedControllers[a] == nil && store.engine(a,wa.pages[0].id) === engineBeforeDetach, "Reattach preserves the original WebView without reloading")
            store.detachWorkspace(a,show:false)
            let previousWindow = store.window
            store.window = testWindow
            testWindow.orderOut(nil)
            let detachedWindow = store.detachedControllers[a]!.window
            let aIndex = store.session.workspaces.firstIndex { $0.id == a }!
            let bIndex = store.session.workspaces.firstIndex { $0.id == b }!
            try expect(store.selectNumberedWorkspace(at:aIndex) && detachedWindow.isVisible && !testWindow.isVisible,
                       "A numbered shortcut to a detached app tab shows only its existing window")
            try expect(store.selectNumberedWorkspace(at:bIndex) && testWindow.isVisible && store.selected?.id == b,
                       "A numbered shortcut to an attached app tab selects it in the existing main window")
            try expect(!store.selectNumberedWorkspace(at:store.session.workspaces.count) && store.selected?.id == b,
                       "An unassigned number leaves the active app tab alone")
            testWindow.orderOut(nil)
            store.window = previousWindow
            store.detachedControllers[a]!.window.close()
            try expect(!store.detachedWorkspaceIDs.contains(a) && Set(store.workspace(a)!.pages.map(\.id)) == Set(pageIDsBeforeDetach), "Closing a detached window returns its app tab without deleting pages")
            testWindow.contentView=nil
            store.selectWorkspace(b);store.setSplit(PageReference(workspaceID:a,pageID:wa.pages[0].id))
            try expect(store.saveBeforeExit(), "Exit synchronously flushes the latest session")
            let exited=BrowserStore(directory:root)
            try expect(exited.session == store.session && exited.split == store.split, "Exit restores all URLs, order, selected tabs, profile IDs and split atomically")
            let fixture=root.appendingPathComponent("link-viewer.json")
            let fixtureLinks:[[String:Any]]=[
                ["id":"one","sourceId":"source","name":"Imported","url":"https://example.com","app":store.workspace(a)!.name,"pinned":true,"emoji":"⭐","category":["name":"Work"]],
                ["id":"two","sourceId":"source","name":"Unassigned","url":"https://example.org","app":"Unknown","pinned":false]]
            try JSONSerialization.data(withJSONObject:["data":["links":fixtureLinks]]).write(to:fixture)
            _=store.importLinkViewer(source:fixture)
            try expect(store.favorites.count == 2 && store.favorites.first?.workspaceID == a && store.favorites.first?.category == "Work", "Link Viewer imports metadata and exact destinations")
            try expect(store.workspace(store.favorites[1].workspaceID) == nil, "Ambiguous imported destinations remain unassigned")
            _=store.importLinkViewer(source:fixture)
            try expect(store.favorites.count == 2, "Link Viewer reimport is idempotent")
            let suite="WorkspaceTabs-checks-"+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            defer{defaults.removePersistentDomain(forName:suite)}
            let prefs=ShortcutPreferences(defaults:defaults)
            let first=ShortcutPreferences.actions[0],second=ShortcutPreferences.actions[1]
            let custom=ShortcutBinding(key:"n",code:45,modifiers:NSEvent.ModifierFlags([.command,.option,.control,.shift]).rawValue)
            try expect(prefs.set(custom,for:first) == nil && prefs.set(custom,for:second) != nil,"Shortcut customization rejects duplicate actions")
            try expect(ShortcutPreferences(defaults:defaults).binding(first) == custom,"Shortcut overrides persist across reload")
            try expect(prefs.reset(first) == nil && prefs.binding(first) == first.initial && prefs.binding(second) == second.initial,"Per-action reset preserves other shortcuts")
            try expect(prefs.set(ShortcutBinding(key:"a",code:0,modifiers:0),for:first) != nil,"Unmodified shortcuts cannot intercept normal typing")
            let tap=ShortcutStroke(key:"",code:0,modifiers:NSEvent.ModifierFlags.command.rawValue,modifierOnly:true)
            let doubleTap=ShortcutBinding(sequence:[tap,tap],key:"",code:0,modifiers:NSEvent.ModifierFlags.command.rawValue)
            try expect(prefs.set(doubleTap,for:first) == nil && prefs.binding(first).label == "⌘ → ⌘", "Modifier-only sequential shortcut is accepted and displayed")
            try expect(prefs.set(ShortcutBinding(sequence:[tap,tap,tap],key:"",code:0,modifiers:tap.modifiers),for:second) != nil,"Ambiguous sequence prefixes are rejected")
            let strokeRecorder=ShortcutStrokeRecorder()
            func keyEvent(_ type:NSEvent.EventType,_ flags:NSEvent.ModifierFlags,_ key:String="",_ code:UInt16=55)->NSEvent {
                NSEvent.keyEvent(with:type,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code)!
            }
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,[.command,.shift],"C",8),preferences:prefs)?.id == "copyURL","Local chord resolves on first keydown before WebKit")
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,"=",24),preferences:prefs)?.id == "zoomIn" && ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,[.command,.shift],"+",24),preferences:prefs)?.id == "zoomIn","Command-Plus zooms in on a US keyboard with or without Shift")
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,";",41),preferences:prefs)?.id == "zoomIn" && ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,"-",27),preferences:prefs)?.id == "zoomOut","Command-Plus on the JIS ; key zooms in and Command-Minus zooms out")
            ShortcutSequenceMonitor.notionFocused={true}
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,[.command,.shift],"+",41),preferences:prefs) == nil && ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,";",41),preferences:prefs)?.id == "zoomIn" && ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,"=",24),preferences:prefs)?.id == "zoomIn","On Notion, Command-Shift-; reaches the page for a new AI chat while Command-; and Command-= still zoom")
            ShortcutSequenceMonitor.notionFocused={false}
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,"0",29),preferences:prefs)?.id == "zoomReset" && !ShortcutPreferences.actions.contains{$0.id == "show"},"Command-0 resets zoom; the Show Browser shortcut is gone")
            try expect(SitePreference.zoom(after:1,step:1) == 1.1 && SitePreference.zoom(after:1,step:-1) == 0.9 && SitePreference.zoom(after:3,step:1) == 3 && SitePreference.zoom(after:0.5,step:-1) == 0.5 && SitePreference.zoom(after:1.3,step:-1) == 1.25 && SitePreference.zoom(after:2,step:0) == 1,"Zoom steps through the site setting levels and stops at the ends")
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,.command,"n",45),preferences:prefs)?.id == "notionCreateMenu","Command-N opens the creation menu before WebKit handles the key")
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,[.command,.option],"˚",40),preferences:prefs)?.id == "notionSearch","Local chord uses physical key despite Option-generated characters")
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,[],"c",8),preferences:prefs) == nil,"Normal text input is never intercepted as an app shortcut")
            try expect(ShortcutSequenceMonitor.localAction(for:keyEvent(.keyDown,[.control,.option],"1",18),preferences:prefs) == nil,"Carbon global chords are not dispatched twice locally")
            try expect(strokeRecorder.consume(keyEvent(.flagsChanged,.command)) == nil && strokeRecorder.consume(keyEvent(.flagsChanged,[])) == tap,"Modifier tap records only after release")
            _=strokeRecorder.consume(keyEvent(.flagsChanged,.command))
            let chord=strokeRecorder.consume(keyEvent(.keyDown,.command,"k",40))
            try expect(chord?.key == "k" && strokeRecorder.consume(keyEvent(.flagsChanged,[])) == nil,"A simultaneous chord never adds a phantom modifier stroke")
            let optionChord=strokeRecorder.consume(keyEvent(.keyDown,[.command,.option],"˚",40))
            try expect(optionChord?.key == "k" && optionChord?.modifiers == NSEvent.ModifierFlags([.command,.option]).rawValue,"Option chord records the base key rather than the generated symbol")
            let shiftedChord=strokeRecorder.consume(keyEvent(.keyDown,[.command,.shift],"C",8))
            try expect(shiftedChord?.key == "c" && shiftedChord?.label == "⇧⌘C","Shift chord records a single normalized stroke")
            let favoriteAction=ShortcutPreferences.actions.first{$0.id == "favorites"}!
            let optionTap=ShortcutStroke(key:"",code:0,modifiers:NSEvent.ModifierFlags.option.rawValue,modifierOnly:true)
            try expect(prefs.set(ShortcutBinding(sequence:[optionTap,optionTap],key:"",code:0,modifiers:optionTap.modifiers),for:favoriteAction) == nil,"Configure the actual Option double-tap favorites shortcut")
            let tapMonitor=ShortcutSequenceMonitor(preferences:prefs)
            var favoriteInvocations=0
            tapMonitor.action={if $0.id == "favorites" {favoriteInvocations += 1}}
            _=tapMonitor.handle(keyEvent(.keyDown,[],"a",0),global:false)
            for _ in 0..<2 {
                _=tapMonitor.handle(keyEvent(.flagsChanged,.option,"",58),global:false)
                _=tapMonitor.handle(keyEvent(.flagsChanged,[],"",58),global:false)
            }
            try expect(favoriteInvocations == 1,"Favorites opens after exactly two Option taps following ordinary typing")
            _=tapMonitor.handle(mouse(.leftMouseDown,20,20),global:false)
            for _ in 0..<2 {
                _=tapMonitor.handle(keyEvent(.flagsChanged,.option,"",58),global:false)
                _=tapMonitor.handle(keyEvent(.flagsChanged,[],"",58),global:false)
            }
            try expect(favoriteInvocations == 2,"Favorites opens after exactly two Option taps following a click")
            _=tapMonitor.handle(keyEvent(.flagsChanged,.option,"",58),global:false)
            _=tapMonitor.handle(keyEvent(.keyDown,.option,"å",0),global:false)
            _=tapMonitor.handle(keyEvent(.flagsChanged,[],"",58),global:false)
            _=tapMonitor.handle(keyEvent(.flagsChanged,.option,"",58),global:false)
            _=tapMonitor.handle(keyEvent(.flagsChanged,[],"",58),global:false)
            try expect(favoriteInvocations == 2,"Option typing plus one tap never triggers favorites")
            var categoryLink=FavoriteLink(title:"Category route",url:"https://example.com",workspaceID:b)
            categoryLink.category=store.workspace(a)!.name
            try expect(store.favoriteWorkspace(categoryLink)?.id == a,"Category name takes precedence over a stale explicit favorite destination")
            categoryLink.category="No matching category"
            try expect(store.favoriteWorkspace(categoryLink)?.id == b,"Unmatched category preserves an explicitly assigned destination")
            let numberPrefs=ShortcutPreferences(defaults:defaults)
            try expect(numberPrefs.setWorkspaceModifiers([.command,.option]) == nil && ShortcutPreferences.numberedActions.allSatisfy{numberPrefs.binding($0).flags == [.command,.option] && numberPrefs.binding($0).code == $0.initial.code},"Numbered tab modifiers update all nine shortcuts while preserving digits")
            let savedOverrides=numberPrefs.overrides
            try expect(numberPrefs.setWorkspaceModifiers([]) != nil && numberPrefs.overrides == savedOverrides,"Empty modifier selection leaves every shortcut unchanged")
            try expect(numberPrefs.setWorkspaceModifiers([.control,.option],reset:true) == nil && ShortcutPreferences.numberedActions.allSatisfy{numberPrefs.binding($0) == $0.initial},"Numbered shortcut group resets together")
            var idWorkspace=store.workspace(a)!
            idWorkspace.notionSpaceID="abcdefabcdefabcdefabcdefabcdefab"
            store.updateWorkspace(idWorkspace)
            categoryLink.categoryWorkspaceID="ABCDEFAB-CDEF-ABCD-EFAB-CDEFABCDEFAB"
            categoryLink.category="Renamed category"
            try expect(store.favoriteWorkspace(categoryLink)?.id == a,"Category Workspace ID survives category rename and normalizes UUID formatting")
            categoryLink.categoryWorkspaceID="invalid"
            try expect(store.favoriteWorkspace(categoryLink) == nil,"Invalid explicit Workspace ID cannot fall back to a different login")
            var updates=0
            let subscription=store.objectWillChange.sink {updates += 1}
            let unchanged=store.workspace(a)!.pages[0]
            store.updatePage(a,unchanged.id,url:URL(string:unchanged.url),title:unchanged.title)
            try expect(updates == 0,"Unchanged page metadata does not invalidate the entire browser UI")
            subscription.cancel()
            let firstWorkspace=store.session.workspaces.first!.id,lastWorkspace=store.session.workspaces.last!.id
            store.selectWorkspace(lastWorkspace);store.cycleWorkspace(1)
            try expect(store.session.selectedWorkspaceID == firstWorkspace,"Next app shortcut wraps from last to first workspace")
            store.cycleWorkspace(-1)
            try expect(store.session.selectedWorkspaceID == lastWorkspace,"Previous app shortcut wraps from first to last workspace")
            let arrow=strokeRecorder.consume(keyEvent(.keyDown,[.command,.option],"\u{F703}",124))
            try expect(arrow?.code == 124 && arrow?.label == "⌥⌘→","Shortcut recorder accepts arrow-key combinations")
            let workspaceOrder=store.session.workspaces.map(\.id)
            store.moveWorkspace(workspaceOrder[0],before:workspaceOrder[1],after:true)
            try expect(store.session.workspaces.map(\.id) == [workspaceOrder[1],workspaceOrder[0]],"Dropping an app tab after its neighbor changes order")
            let pagesBefore=store.workspace(a)!.pages
            if pagesBefore.count>1 {
                let first=pagesBefore[0].id,last=pagesBefore.last!.id,selected=store.workspace(a)!.selectedPageID
                let liveEngine=store.engine(a,first)
                try expect(store.movePage(first,in:a,relativeTo:last,after:true) && store.workspace(a)!.pages.last!.id == first,"Browser tab can move after its last neighbor")
                try expect(store.workspace(a)!.selectedPageID == selected && store.engine(a,first) === liveEngine,"Reordering preserves selection and the live WebView")
                var pinned=store.workspace(a)!.pages[0];pinned.pinned=true;store.updateBrowserTab(pinned,in:a)
                try expect(!store.movePage(first,in:a,relativeTo:pinned.id,after:false),"Browser tab reorder preserves pinned groups")
            }
            try expect(store.tabSearchRows("").count == store.session.workspaces.reduce(0){$0+$1.pages.count},"All-tabs picker includes every workspace")
            try expect(store.tabSearchRows("Alpha 127.0.0.1").allSatisfy{$0.workspace.id == a} && !store.tabSearchRows("Alpha 127.0.0.1").isEmpty,"All-tabs search combines workspace and URL terms")
            store.selectWorkspace(a);store.selectWorkspace(b);store.runCommand("lastWorkspace")
            try expect(store.session.selectedWorkspaceID == a,"Previous-workspace command returns to last workspace")
            func runNotionScript(_ script:String) async throws {
                let _:Any = try await withCheckedThrowingContinuation { continuation in
                    ea.webView.callAsyncJavaScript(script,arguments:["action":"notionChat"],in:nil,in:.page) { continuation.resume(with:$0) }
                }
            }
            let actionScript=NotionActions.script.replacingOccurrences(of:"location.protocol",with:"'https:'").replacingOccurrences(of:"location.hostname",with:"'app.notion.com'")
            _ = try await ea.webView.evaluateJavaScript("document.body.innerHTML='<button onclick=\"window.actionClicks++\">New chat</button>';window.actionClicks=0")
            try await runNotionScript(actionScript)
            let clicked=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
            try expect(clicked == 1,"Notion action clicks the uniquely named visible control")
            _ = try await ea.webView.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<button>New chat</button>')")
            try await runNotionScript(actionScript)
            let duplicateClicks=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
            try expect(duplicateClicks == 1,"Ambiguous Notion controls are not clicked")
            try await runNotionScript(NotionActions.script)
            let offHostClicks=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
            try expect(offHostClicks == 1,"Notion actions reject non-Notion hosts")
            for (action,label) in [("notionPage","New page"),("notionMeeting","New meeting note")] {
                _ = try await ea.webView.evaluateJavaScript("document.body.innerHTML='<button onclick=\"window.actionClicks++\">\(label)</button>';window.actionClicks=0")
                let _:Any = try await withCheckedThrowingContinuation { continuation in
                    ea.webView.callAsyncJavaScript(actionScript,arguments:["action":action],in:nil,in:.page) {continuation.resume(with:$0)}
                }
                let result=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
                try expect(result == 1,"Notion action detects creation control: \(action)")
            }
            _ = try await ea.webView.evaluateJavaScript(#"document.body.innerHTML='';window.actionClicks=0;const chatTab=document.createElement('div');chatTab.setAttribute('role','tab');chatTab.setAttribute('aria-label','Chat, 13 unread chats');chatTab.textContent='Chat13';chatTab.onclick=()=>{const b=document.createElement('button');b.textContent='New chat';b.onclick=()=>window.actionClicks++;document.body.appendChild(b)};document.body.appendChild(chatTab);true"#)
            try await runNotionScript(actionScript)
            let unreadChatClicks=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
            try expect(unreadChatClicks == 1,"Notion chat action accepts sidebar labels with unread counts")
            _ = try await ea.webView.evaluateJavaScript(#"document.body.innerHTML='<nav aria-label="Sidebar"><button aria-haspopup="menu" id="switcher">Workspace</button><button aria-haspopup="menu" aria-label="Library, Trash, more…">Library</button></nav>';window.actionClicks=0;document.getElementById('switcher').onclick=()=>{const b=document.createElement('button');b.textContent='Settings';b.onclick=()=>window.actionClicks++;document.body.appendChild(b)};true"#)
            let settingsResult:Any = try await withCheckedThrowingContinuation { continuation in
                ea.webView.callAsyncJavaScript(actionScript,arguments:["action":"notionSettings"],in:nil,in:.page) {continuation.resume(with:$0)}
            }
            let settingsClicks=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
            try expect((settingsResult as? [String:Any])?["ok"] as? Bool == true && settingsClicks == 1,"Notion settings opens through the workspace switcher, ignoring Library")
            _ = try await ea.webView.evaluateJavaScript(#"document.body.innerHTML='<nav aria-label="Sidebar"><button onclick="window.sidebarClicks++">Search</button></nav><div class="notion-frame"><button onclick="window.actionClicks++">Search</button><button onclick="window.actionClicks++">Settings</button></div>';window.actionClicks=0;window.sidebarClicks=0;true"#)
            let _:Any = try await withCheckedThrowingContinuation { continuation in
                ea.webView.callAsyncJavaScript(actionScript,arguments:["action":"notionSearch"],in:nil,in:.page) {continuation.resume(with:$0)}
            }
            let sidebarSearch=try await ea.webView.evaluateJavaScript("window.sidebarClicks*10+window.actionClicks") as? Int
            try expect(sidebarSearch == 10,"Workspace search presses the sidebar's Search, never a database's")
            _ = try await ea.webView.evaluateJavaScript(#"document.body.innerHTML='<div class="notion-frame"><button onclick="window.actionClicks++">Search</button><button onclick="window.actionClicks++">Settings</button></div>';window.actionClicks=0;true"#)
            let pageOnly:Any = try await withCheckedThrowingContinuation { continuation in
                ea.webView.callAsyncJavaScript(actionScript,arguments:["action":"notionSettings"],in:nil,in:.page) {continuation.resume(with:$0)}
            }
            let pageOnlyClicks=try await ea.webView.evaluateJavaScript("window.actionClicks") as? Int
            try expect((pageOnly as? [String:Any])?["ok"] as? Bool == false && pageOnlyClicks == 0,"A database's own Search and Settings buttons are never pressed for the workspace ones")
            let settingsElapsed=(settingsResult as? [String:Any])?["elapsedMS"] as? Double ?? .infinity
            print("METRIC Settings workspace-menu traversal: \(settingsElapsed) ms (previous fixed wait: at least 1200 ms)")
            try expect(settingsElapsed < 1000,"Visible Notion settings no longer waits for the old fixed delay")
            let readyChild=store.addPage(to:a,url:"http://127.0.0.1:48761/slow-page",load:false)!
            readyChild.navigate("http://127.0.0.1:48761/slow-page",notionAction:"notionChat")
            try await wait {readyChild.pendingNotionAction == nil}
            try expect(readyChild.webView.isLoading,"Notion action starts at DOM readiness before slow subresources finish")
            try expect(readyChild.webView.configuration.userContentController.userScripts.count == 1,"DOM readiness hook is removed before action execution to prevent duplicate creation")
            store.closePage(readyChild.pageID,in:a)
            let sourceRef=PageReference(workspaceID:a,pageID:wa.pages[0].id)
            store.selectWorkspace(a);store.selectPage(sourceRef.pageID,in:a);store.setSplit(nil)
            let dragTab=store.addPage(to:a,url:"http://127.0.0.1:48761/",load:false)!
            let dragRef=PageReference(workspaceID:a,pageID:dragTab.pageID)
            store.selectPage(sourceRef.pageID,in:a)
            try expect(store.dropForSplit(dragRef,side:.right) && store.selectedPage?.id == sourceRef.pageID && store.split == dragRef && store.session.splitOrientation == "horizontal","Dropping a tab on the right half starts a same-app-tab Split with it on the right")
            try expect(store.dropForSplit(dragRef,side:.left) && store.selectedPage?.id == dragRef.pageID && store.split == nil,"Dragging the second pane's only tab back ends the Split without moving any other tab")
            store.selectPage(sourceRef.pageID,in:a)
            try expect(store.dropForSplit(dragRef,side:.left) && store.selectedPage?.id == dragRef.pageID && store.split == sourceRef && store.secondPanePageIDs() == [sourceRef.pageID],"Dropping a tab on the left half pairs it with the tab that was showing and leaves the rest alone")
            store.setSplit(nil)
            try expect(store.dropForSplit(dragRef,side:.right) && store.split == dragRef && store.secondPanePageIDs() == [dragRef.pageID],"Dragging the visible tab to the right moves only that tab")
            store.setSplit(nil)
            try expect(store.dropForSplit(dragRef,side:.bottom) && store.split == dragRef && store.selectedPage?.id != dragRef.pageID && store.session.splitOrientation == "vertical","Dropping the visible tab itself on the bottom pairs it with its neighbour in a vertical Split")
            let otherApp=PageReference(workspaceID:b,pageID:store.workspace(b)!.pages[0].id)
            try expect(store.dropForSplit(otherApp,side:.right) && store.split == otherApp && store.selected?.id == a,"Dropping another app tab's page replaces the second pane without leaving the current app tab")
            // Same-app-tab Split: each tab is listed in exactly one pane.
            store.setSplit(nil);store.session.splitOrientation="horizontal";store.selectWorkspace(a);store.selectPage(sourceRef.pageID,in:a)
            let third=store.addPage(to:a,url:"http://127.0.0.1:48761/",load:false)!
            let thirdRef=PageReference(workspaceID:a,pageID:third.pageID)
            store.selectPage(sourceRef.pageID,in:a)
            _=store.dropForSplit(dragRef,side:.right)
            func strips()->(first:[UUID],second:[UUID]) {(store.paneTabs(in:a,second:false).map(\.id),store.paneTabs(in:a,second:true).map(\.id))}
            let allInGroup=Set(store.visibleGroupPages(in:a).map(\.id))
            try expect(strips().second == [dragRef.pageID] && !strips().first.contains(dragRef.pageID) && Set(strips().first+strips().second) == allInGroup,"A same-app-tab Split lists every tab in exactly one pane")
            try expect(store.dropForSplit(thirdRef,side:.right) && store.split == thirdRef && Set(strips().second) == [dragRef.pageID,thirdRef.pageID] && Set(strips().first).isDisjoint(with:strips().second),"Dropping another tab on the second pane moves it there and keeps the pane's earlier tab")
            try expect(store.dropForSplit(thirdRef,side:.left) && store.selectedPage?.id == thirdRef.pageID && store.split == dragRef && strips().second == [dragRef.pageID],"Dragging the second pane's visible tab to the first pane hands the second pane to its other tab")
            let firstBefore=strips().first
            store.swapSplit()
            try expect(store.selectedPage?.id == dragRef.pageID && strips().first == [dragRef.pageID] && Set(strips().second) == Set(firstBefore),"Swapping panes swaps their tab lists")
            store.swapSplit()
            try expect(store.split == dragRef && strips().second == [dragRef.pageID] && strips().first == firstBefore,"Swapping back restores both tab lists")
            let fromSecond=store.addPage(to:a,url:"http://127.0.0.1:48761/",load:false)!
            store.setSplit(PageReference(workspaceID:a,pageID:fromSecond.pageID))
            try expect(store.split?.pageID == fromSecond.pageID && store.selectedPage?.id != fromSecond.pageID && strips().second.contains(dragRef.pageID),"A tab opened from the second pane opens there and leaves the first pane's tab showing")
            store.closePage(fromSecond.pageID,in:a)
            try expect(store.split == dragRef,"Closing the second pane's visible tab shows its other tab instead of ending the Split")
            let keptMain=store.selectedPage?.id
            let keptStrips=strips()
            store.selectWorkspace(b)
            try expect(store.split == nil && store.selected?.id == b,"Leaving an app tab that is split within itself shows the next app tab on its own")
            store.selectWorkspace(a)
            try expect(store.split == dragRef && store.selectedPage?.id == keptMain && strips().first == keptStrips.first && strips().second == keptStrips.second && !keptStrips.second.isEmpty,"Returning to the app tab restores its own Split and tab lists")
            for id in strips().second where id != dragRef.pageID {_=store.movePageToPane(PageReference(workspaceID:a,pageID:id),second:false)}
            try expect(store.split != nil && strips().second.count == 1,"Tabs can be moved back to the first pane one at a time")
            store.closePage(strips().second[0],in:a)
            try expect(store.split == nil && store.paneTabs(in:a,second:false).map(\.id) == store.visibleGroupPages(in:a).map(\.id),"Closing the second pane's last tab ends the Split and shows all tabs again")
            if store.page(dragRef) != nil {store.closePage(dragRef.pageID,in:a)}
            // The first pane's only tab is closed: the Split ends on the other pane's tab.
            store.selectPage(thirdRef.pageID,in:a);store.setSplit(sourceRef)
            for id in strips().first where id != thirdRef.pageID {_=store.movePageToPane(PageReference(workspaceID:a,pageID:id),second:true)}
            let shownSecond=store.split?.pageID
            try expect(strips().first == [thirdRef.pageID] && shownSecond != nil,"All but one tab can be moved to the second pane")
            store.closePage(thirdRef.pageID,in:a)
            try expect(store.split == nil && store.selectedPage?.id == shownSecond && store.secondPanePageIDs().isEmpty,"Closing the first pane's only tab ends the Split and keeps the other pane's tab showing")
            store.setSplit(nil);store.session.splitOrientation="horizontal"
            // Pinned tabs remember the page to reopen.
            let pinTab=store.addPage(to:a,url:"http://127.0.0.1:48761/pin-home?token=secret&view=1",load:false)!
            let pinRef=PageReference(workspaceID:a,pageID:pinTab.pageID)
            var pinDraft=BrowserTabEditor.draft(store.page(pinRef)!,pinning:true)
            try expect(pinDraft.pinned == true && pinDraft.pinnedURL == store.page(pinRef)!.url,"Pinning proposes the page now showing as the page to reopen")
            try expect(store.updateBrowserTab(pinDraft,in:a) && store.page(pinRef)!.pinnedURL == "http://127.0.0.1:48761/pin-home?view=1","The pinned page is saved without sign-in tokens")
            store.updatePage(a,pinRef.pageID,url:URL(string:"http://127.0.0.1:48761/somewhere-else")!,title:nil)
            try expect(store.page(pinRef)!.url.hasSuffix("/somewhere-else") && store.page(pinRef)!.pinnedURL == "http://127.0.0.1:48761/pin-home?view=1","Browsing inside a pinned tab does not change its pinned page")
            store.restorePinnedURLs()
            try expect(store.page(pinRef)!.url == "http://127.0.0.1:48761/pin-home?view=1","At launch a pinned tab starts from its pinned page")
            pinDraft=store.page(pinRef)!;pinDraft.pinnedURL="not a url"
            try expect(!store.updateBrowserTab(pinDraft,in:a) && store.page(pinRef)!.pinnedURL == "http://127.0.0.1:48761/pin-home?view=1","An invalid pinned URL is rejected and the saved one kept")
            pinDraft=store.page(pinRef)!;pinDraft.pinnedURL=nil
            try expect(store.updateBrowserTab(pinDraft,in:a) && store.page(pinRef)!.pinned == true && store.page(pinRef)!.pinnedURL == nil,"A pinned tab may keep no pinned page and restore the last page instead")
            pinDraft=store.page(pinRef)!;pinDraft.pinnedURL="http://127.0.0.1:48761/pin-home";_=store.updateBrowserTab(pinDraft,in:a)
            pinDraft=store.page(pinRef)!;pinDraft.pinned=false
            try expect(store.updateBrowserTab(pinDraft,in:a) && store.page(pinRef)!.pinnedURL == nil,"Unpinning forgets the pinned page")
            store.closePage(pinRef.pageID,in:a)
            store.selectWorkspace(a);store.selectPage(sourceRef.pageID,in:a)
            try expect(!store.dropForSplit(PageReference(workspaceID:a,pageID:UUID()),side:.right) && store.split == nil,"Dropping an unknown tab does not start a Split")
            let sourceURL=store.page(sourceRef)!.url
            for action in NotionActions.creationIDs.sorted() {
                let previousCount=store.workspace(a)!.pages.count
                let child=store.openNotionActionTab(action,from:sourceRef)!
                try expect(child.pageID != sourceRef.pageID && child.profileID == ea.profileID && store.workspace(a)!.pages.count == previousCount+1 && child.pendingNotionAction == action,"Creation command queues once in a new tab with the same login: \(action)")
                try expect(store.page(sourceRef)!.url == sourceURL && store.engine(a,sourceRef.pageID) === ea,"Creation command preserves the original live tab: \(action)")
                store.closePage(child.pageID,in:a)
                try expect(child.pendingNotionAction == nil,"Closing an unready action tab cancels its queued command")
            }
            store.selectPage(sourceRef.pageID,in:a)
            let right=store.addPage(to:a,url:"http://127.0.0.1:48761/")!
            store.selectPage(sourceRef.pageID,in:a)
            let rightRef=PageReference(workspaceID:a,pageID:right.pageID)
            store.setSplit(rightRef)
            let splitChild=store.openNotionActionTab("notionChat",from:rightRef)!
            try expect(store.selectedPage?.id == sourceRef.pageID && store.split?.pageID == splitChild.pageID,"Creation in same-workspace Split preserves the left pane and opens on the right")
            store.closePage(splitChild.pageID,in:a);store.closePage(right.pageID,in:a);store.setSplit(nil)
            try expect(!NotionActions.creationIDs.contains("notionSettings") && !NotionActions.creationIDs.contains("notionSearch"),"Settings and search stay in the current tab")
            let oldFavorites=store.session.favorites,oldCache=store.notion.state.cache
            var z=FavoriteLink(title:"Zulu",url:"https://example.com",workspaceID:a);z.category="Beta";z.order=0
            var x=FavoriteLink(title:"Alpha",url:"https://example.com",workspaceID:a);x.category="Alpha";x.order=0
            var pinned=FavoriteLink(title:"Pinned",url:"https://example.com",workspaceID:a);pinned.category="Alpha";pinned.order=99;pinned.pinned=true;pinned.iconFile="fixture.png"
            let unclassified=FavoriteLink(title:"Unclassified",url:"https://example.com",workspaceID:a)
            store.session.favorites=[unclassified,z,x,pinned]
            store.notion.state.cache=LinkData(syncedAt:"",sources:[
                SourceMeta(id:"first",categories:[Category(id:"a",name:"Alpha",order:1),Category(id:"b",name:"Beta",order:5)],tags:[]),
                SourceMeta(id:"second",categories:[Category(id:"b2",name:" Beta ",order:0),Category(id:"b3",name:"Beta",order:8)],tags:[])
            ],links:[])
            let sections=store.favoriteSections()
            try expect(sections.map(\.title) == ["Beta","Alpha","未分類"] && sections[1].links.map(\.title) == ["Pinned","Alpha"],"Favorites use category Order, then pinned and link Order; uncategorized is last")
            store.exportLauncherIndex()
            try expect(store.lastLauncherIndex?.favorites.map(\.title) == sections.flatMap(\.links).map(\.title) && store.lastLauncherIndex?.favorites.first?.category == "Beta","Raycast and native favorites share identical sections and order")
            store.session.favorites=oldFavorites;store.notion.state.cache=oldCache
            // Idle persistence must not rewrite any files or instantiate hidden tabs.
            store.snapshot();_ = store.save()
            let writes=store.persistenceWrites,live=store.liveEngineCount
            let indexURL=root.appendingPathComponent("raycast-index.json")
            let indexBefore=try FileManager.default.attributesOfItem(atPath:indexURL.path)[.modificationDate] as? Date
            let saveStart=Date()
            for _ in 0..<100 { _ = store.save();_ = store.tabSearchRows("Alpha") }
            let elapsed=Date().timeIntervalSince(saveStart)*1000
            let indexAfter=try FileManager.default.attributesOfItem(atPath:indexURL.path)[.modificationDate] as? Date
            try expect(store.persistenceWrites == writes && indexBefore == indexAfter,"100 idle saves perform zero session or Raycast index writes")
            try expect(store.liveEngineCount == live,"Searching hidden tabs never allocates WebViews")
            print(String(format:"METRIC 100 idle saves and searches: %.2f ms",elapsed))
            let beforeRefresh=ea.refreshPasses
            for _ in 0..<100 {ea.refresh()}
            try await wait {ea.refreshPasses > beforeRefresh}
            try expect(ea.refreshPasses == beforeRefresh+1,"100 queued WebKit refreshes coalesce into one pass")
            var disposable:BrowserEngine?=store.addPage(to:a,url:"about:blank")
            let disposableID=disposable!.pageID
            weak var released=disposable
            store.closePage(disposableID,in:a);disposable=nil
            try await wait {released == nil}
            try expect(released == nil,"Closing a tab releases its engine and observers")
            let icons=root.appendingPathComponent("Icons")
            try FileManager.default.createDirectory(at:icons,withIntermediateDirectories:true)
            let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1024,pixelsHigh:1024,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:icons.appendingPathComponent("large.png"))
            let cache=LocalIconCache(),image=cache.image(directory:root,name:"large.png")
            let imageStart=Date()
            for _ in 0..<1000 {_ = cache.image(directory:root,name:"large.png")}
            try expect(cache.decodeCount == 1 && image != nil && image!.size.width<=128,"1000 icon lookups reuse one downsampled image")
            try expect(cache.image(directory:root,name:"../outside.png") == nil,"Icon cache rejects traversal paths")
            print(String(format:"METRIC 1000 cached icon lookups: %.2f ms",Date().timeIntervalSince(imageStart)*1000))
            let iconClient=NotionClient()
            let remotePage:JSONObject=["id":UUID().uuidString,"last_edited_time":"2026-11-07T00:00:00Z"]
            let downloaded=try await iconClient.downloadIcon(URL(string:"http://127.0.0.1:48761/icon.png")!,page:remotePage,directory:icons)
            let cachedDownload=try await iconClient.downloadIcon(URL(string:"http://127.0.0.1:1/unreachable")!,page:remotePage,directory:icons)
            try expect(downloaded == cachedDownload && FileManager.default.fileExists(atPath:downloaded),"Unchanged Notion icon reuses disk cache without another network request")
            store.exportLauncherIndex()
            let launcherFile=root.appendingPathComponent("raycast-index.json")
            let launcher=try JSONDecoder().decode(LauncherIndex.self,from:Data(contentsOf:launcherFile))
            try expect(launcher.tabs.count == store.tabSearchRows("").count && launcher.workspaces.count == store.session.workspaces.count,"Raycast exports all tabs and workspaces")
            let bridgeURL=URL(string:"workspacetabs://launch?token=\(launcher.token)&kind=tab&id=\(wa.pages[0].id)&workspace=\(a)")!
            try expect(LauncherRequest.parse(bridgeURL,token:launcher.token)?.workspaceID == a,"Raycast routes an authenticated tab ID in its workspace")
            try expect(LauncherRequest.parse(bridgeURL,token:"wrong") == nil && LauncherRequest.parse(URL(string:bridgeURL.absoluteString+"&id=duplicate")!,token:launcher.token) == nil,"Raycast rejects invalid token and duplicate parameters")
            try expect(!BrowserStore.launcherCommandIDs.contains("quit") && !BrowserStore.launcherCommandIDs.contains("close"),"Raycast command allowlist excludes destructive operations")
            let permissions=try FileManager.default.attributesOfItem(atPath:launcherFile.path)[.posixPermissions] as? NSNumber
            try expect(permissions?.intValue == 0o600,"Raycast index is readable only by the file owner")
            store.save()
            let reordered=BrowserStore(directory:root)
            try expect(reordered.session.workspaces == store.session.workspaces,"App and browser tab order survive reload")
            try await WorkflowChecks.run(root:root,webView:ea.webView)
            try await StabilityChecks.run(root:root)
            try await StartupSafetyChecks.run(root:root)
            try await TabGroupChecks.run(root:root)
            try await ProductivityChecks.run(root:root)
            try await NotionAccountChecks.run()
            try await GroupLoginChecks.run(root:root)
            try await AgentChatChecks.run()
            reordered.shutdown()
            exited.shutdown();loaded.shutdown();store.shutdown()
            for id in profiles { try? await WKWebsiteDataStore.remove(forIdentifier:id) }
            print("PASS Browser checks complete")
            return 0
        } catch {
            print("FAIL \(error)")
            for id in profiles { try? await WKWebsiteDataStore.remove(forIdentifier:id) }
            return 1
        }
    }
    static func wait(_ predicate: () -> Bool) async throws {
        let end=Date().addingTimeInterval(20)
        while !predicate() {
            if Date()>end {throw Failure.check("Timed out waiting for WebKit")}
            try await Task.sleep(nanoseconds:100_000_000)
        }
    }
}

@MainActor private final class EscapeCheckWindow: BrowserWindow {
    var fullscreenRequests=0
    override func performFullscreenTransition(_ sender: Any?) { fullscreenRequests += 1 }
}

@MainActor private final class EscapeCheckResponder: NSView {
    var received=0
    var forwardToWindow=false
    var requestFullscreen=false
    override var acceptsFirstResponder:Bool {true}
    override func keyDown(with event:NSEvent) {
        received += 1
        if requestFullscreen {window?.toggleFullScreen(nil)}
        if forwardToWindow {super.keyDown(with:event)}
    }
}
