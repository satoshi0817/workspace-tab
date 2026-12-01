import SwiftUI
import AppKit
import WebKit
import WorkspaceCore

struct WorkspaceEditor:View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store:BrowserStore
    @State var draft:BrowserWorkspace
    @State private var detectionMessage=""
    private enum Tab {case basic,login,display,notion}
    private var emailSize:Binding<Double> {
        Binding(get:{draft.accountEmailStyle.size},set:{if $0.isFinite {draft.accountEmailSize=min(200,max(8,$0.rounded()))}})
    }
    private var emailOpacity:Binding<Double> {
        Binding(get:{(draft.accountEmailStyle.opacity*100).rounded()},set:{if $0.isFinite {draft.accountEmailOpacity=min(100,max(1,$0.rounded()))/100}})
    }
    @State private var tab=Tab.basic
    /// Why saving is blocked, so a problem on another tab is never invisible.
    private var problem:String? {
        if draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return L("名前を入力してください。")}
        if BrowserAddress.url(draft.homeURL) == nil {return L("NotionタブのホームURLを確認してください。")}
        if draft.notionAutoRoute == true && NotionWorkspace.normalizedID(draft.notionSpaceID) == nil {return L("リンクの自動振り分けには、NotionタブでワークスペースIDの設定が必要です。")}
        return nil
    }
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(L("アプリタブを編集")).font(.title2.weight(.semibold))
            Picker("",selection:$tab) {
                Text(L("基本")).tag(Tab.basic);Text(L("ログイン")).tag(Tab.login);Text(L("表示")).tag(Tab.display);Text("Notion").tag(Tab.notion)
            }.pickerStyle(.segmented).labelsHidden()
            Form {
                switch tab {
                case .basic:
                    Section {
                        TextField(L("名前"),text:$draft.name)
                        TextField(L("絵文字・文字"),text:$draft.emoji)
                        IconSelectionRow(store:store,file:$draft.iconFile)
                    }
                    Section {
                        ColorPickerRow(selection:$draft.color)
                        Picker(L("文字色"),selection:Binding(get:{draft.textColor ?? "auto"},set:{draft.textColor=$0 == "auto" ? nil:$0})) {
                            Text(L("自動")).tag("auto");Text(L("白")).tag("white");Text(L("黒")).tag("black")
                        }.pickerStyle(.segmented)
                        Toggle(L("タブを固定"),isOn:$draft.pinned)
                    }
                case .login:
                    Section {
                        Picker(L("ログイン環境"),selection:$draft.profileID) {ForEach(store.session.profiles){profile in Text(profile.name).tag(profile.id)}}
                        Button(L("新しい環境")) {draft.profileID=store.createProfile(name:draft.name+L(" の新しい環境"))}
                    } footer:{
                        Text(L("同じ環境を選んだアプリタブはログイン状態を共有します。")+"\n"+L("この環境のNotionに複数のアカウントでログインしていると、新しいタブでNotionを開くときにアカウントを選べます。"))
                    }
                case .display:
                    Section {
                        Picker(L("Notionタブにアカウントのアバターを表示"),selection:Binding(get:{draft.showNotionAvatar.map{$0 ? "on":"off"} ?? "default"},set:{draft.showNotionAvatar=$0 == "default" ? nil:$0 == "on"})) {
                            Text(L("全体の設定に従う")).tag("default");Text(L("表示する")).tag("on");Text(L("表示しない")).tag("off")
                        }
                        Text(L("ここで「表示する」「表示しない」を選ぶと、全体の設定より優先されます。")).font(.caption).foregroundStyle(.secondary)
                        Toggle(L("メールアドレスをページ上に大きく表示"),isOn:Binding(get:{draft.showAccountEmail ?? false},set:{draft.showAccountEmail=$0 ? true:nil}))
                        Picker(L("表示位置"),selection:Binding(get:{draft.accountEmailStyle.centered ? "center":"bottomTrailing"},set:{draft.accountEmailPosition=$0 == "center" ? "center":nil})) {
                            Text(L("右下")).tag("bottomTrailing");Text(L("中央")).tag("center")
                        }.pickerStyle(.segmented)
                        HStack {
                            Text(L("文字サイズ"))
                            Slider(value:emailSize,in:8...200)
                            TextField(L("文字サイズ"),value:emailSize,format:.number.precision(.fractionLength(0)))
                                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing).frame(width:58)
                                .help(L("8〜200を入力。スライダーと連動します"))
                            Text("pt")
                        }
                        HStack {
                            Text(L("文字の濃さ"))
                            Slider(value:emailOpacity,in:1...100)
                            TextField(L("文字の濃さ"),value:emailOpacity,format:.number.precision(.fractionLength(0)))
                                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing).frame(width:58)
                                .help(L("1〜100を入力。スライダーと連動します"))
                            Text("%")
                        }
                    } footer:{Text(L("このアプリタブのNotionタブすべてに表示します。タブ列の@ボタンでブラウザタブごとに切り替えられます。"))}
                    Section {
                        Toggle(L("Notionのサイドバーを着色"),isOn:$draft.cssEnabled)
                        HStack {
                            Text(L("濃さ"))
                            Slider(value:$draft.cssStrength,in:0...1)
                            TextField(L("濃さ"),value:Binding(get:{draft.cssStrength*100},set:{value in
                                guard value.isFinite else {return}
                                draft.cssStrength=min(100,max(0,value))/100
                            }),format:.number.precision(.fractionLength(0...1)))
                                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
                                .multilineTextAlignment(.trailing).frame(width:58)
                                .accessibilityLabel(L("濃さ（0〜100パーセント）"))
                                .help(L("0〜100を入力。スライダーと連動します"))
                            Text("%")
                        }.disabled(!draft.cssEnabled)
                    } footer:{Text(L("指定したNotionドメインだけに適用します。ページ本文や画像の透明度は変更しません。Notionの更新で着色が効かなくなる場合はオフにできます。"))}
                case .notion:
                    Section {
                        TextField(L("ホームURL"),text:$draft.homeURL)
                        TextField(L("NotionワークスペースID（任意）"),text:Binding(get:{draft.notionSpaceID ?? ""},set:{draft.notionSpaceID=$0.isEmpty ? nil:$0}))
                        Button(L("現在のNotionページから設定")) {
                            guard let pageID=store.workspace(draft.id)?.selectedPageID,let engine=store.engine(draft.id,pageID) else {return}
                            let url=engine.webView.url
                            detectionMessage=L("確認中…")
                            engine.detectNotionWorkspace { id in
                                guard let id,let url,engine.webView.url == url else {detectionMessage=L("現在のページに一致するワークスペースIDを取得できませんでした。Notionのページを開いて再試行するか、IDを手入力してください。");return}
                                draft.notionSpaceID=id;draft.homeURL=BrowserAddress.savedURL(url);draft.notionAutoRoute=true
                                detectionMessage=L("ワークスペースIDとホームURLを設定しました。保存で適用します。")
                            }
                        }
                        if !detectionMessage.isEmpty {Text(detectionMessage).font(.caption).foregroundStyle(.secondary)}
                    }
                    Section {
                        Toggle(L("このワークスペースのリンクを自動で振り分ける"),isOn:Binding(get:{draft.notionAutoRoute ?? false},set:{draft.notionAutoRoute=$0}))
                    } footer:{Text(L("IDとホームURLの環境（本番／開発）を照合します。判定不能・複数候補では切り替えません。Notionの内部仕様変更で自動取得できなくなる場合があります。"))}
                }
            }.formStyle(.grouped)
            HStack {
                Text(draft.name.isEmpty ? " ":draft.name).lineLimit(1).padding(.horizontal,10).padding(.vertical,5).foregroundStyle(Palette.ink(draft.color,preference:draft.textColor)).background(Palette.color(draft.color),in:RoundedRectangle(cornerRadius:7)).accessibilityHidden(true)
                if let problem {Label(problem,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)}
            }
            HStack {Spacer();Button(L("キャンセル")){dismiss()}.keyboardShortcut(.cancelAction);Button(L("保存")) {
                if store.workspace(draft.id)?.profileID != draft.profileID {
                    let alert=NSAlert();alert.messageText=L("ログイン環境を切り替えますか？");alert.informativeText=L("このアプリタブのページを新しい環境で読み直します。元の環境のログイン情報は残します。入力途中の内容は保存されません。");alert.addButton(withTitle:L("キャンセル"));alert.addButton(withTitle:L("切り替える"))
                    guard alert.runModal() == .alertSecondButtonReturn else{return}
                }
                draft.notionSpaceID=NotionWorkspace.normalizedID(draft.notionSpaceID);draft.homeURL=BrowserAddress.url(draft.homeURL)!.absoluteString;draft.emoji=String(draft.emoji.prefix(4));store.updateWorkspace(draft);dismiss()
            }.keyboardShortcut(.defaultAction).disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || BrowserAddress.url(draft.homeURL) == nil || (draft.notionAutoRoute == true && NotionWorkspace.normalizedID(draft.notionSpaceID) == nil))}
        }.padding(20).frame(width:640,height:560)
    }
}
struct BrowserSettings:View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store:BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var editingProfile:LoginProfile?
    @State private var section="表示"
    private let sections=[("表示","paintpalette"),("リンクの受け取り","link"),("ログイン環境","person.crop.circle"),("ショートカット","keyboard"),("Notion保存","cloud"),("作業","square.stack"),("診断","waveform.path.ecg"),("バックアップ","externaldrive")]
    var body:some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:8) {
                Text(L("設定")).font(.title2.bold()).padding(12)
                ForEach(sections,id:\.0){item in
                    Button {section=item.0} label:{
                        Label(Localization.text(item.0),systemImage:item.1).frame(maxWidth:.infinity,alignment:.leading).padding(12)
                            .foregroundStyle(section == item.0 ? Color.white:Color.primary)
                            .background(section == item.0 ? Color.accentColor:Color.clear,in:RoundedRectangle(cornerRadius:10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(10).frame(width:190).settingsGlass().padding(12)
            VStack(alignment:.leading,spacing:0) {
                HStack {Text(Localization.text(section)).font(.title2.weight(.semibold));Spacer();Button(L("完了")){dismiss()}.keyboardShortcut(.cancelAction)}.padding(24)
                Form {
                    if section == "表示" {
                        Section(L("外観")) {
                            LanguagePicker()
                            Text(L("アプリの表示言語を変更します。Webサイトの言語は変更しません。")).font(.caption).foregroundStyle(.secondary)
                            Picker(L("テーマ"),selection:$store.session.theme){Text(L("システム")).tag("system");Text(L("ライト")).tag("light");Text(L("ダーク")).tag("dark")}
                            Picker(L("アプリタブの位置"),selection:$store.session.sidebarPosition){Text(L("左側")).tag("left");Text(L("上部")).tag("top")}
                            Picker(L("サイドバー"),selection:$store.session.sidebarMode){Text(L("通常")).tag("full");Text(L("アイコンのみ")).tag("icons");Text(L("左端で展開")).tag("hover")}.disabled(store.session.sidebarPosition != "left")
                            Toggle(L("Notionタブにアカウントのアバターを表示"),isOn:Binding(get:{store.session.showNotionAvatars ?? true},set:{store.session.showNotionAvatars=$0 ? nil:false;store.changed()}))
                            Text(L("アプリタブごとの設定（アプリタブの設定 → 表示）で選んだ内容が、この設定より優先されます。")).font(.caption).foregroundStyle(.secondary)
                        }
                    } else if section == "リンクの受け取り" {
                        NotionLinkRoutingSettings(routing:store.linkRouting)
                        LinkRuleSettings(store:store)
                    } else if section == "ログイン環境" {
                        Section {
                            ForEach(store.session.profiles){profile in
                                HStack {VStack(alignment:.leading,spacing:4){Text(profile.name);Text(profile.accountNote.isEmpty ? L("アカウントのメモなし"):profile.accountNote).font(.caption).foregroundStyle(.secondary)};Spacer();Button(L("編集…")){editingProfile=profile}}
                            }
                        } footer:{Text(L("同じ環境を選んだアプリタブはログイン状態を共有します。アカウント名は確認用のメモです。"))}
                    } else if section == "ショートカット" {
                        ShortcutSettings()
                    } else if section == "Notion保存" {
                        NotionLibrarySettings(library:store.notion)
                    } else if section == "作業" {
                        WorkflowSettings(store:store)
                    } else if section == "診断" {
                        SafeStartupSettings(store:store)
                        MicrophoneSettings()
                        NotionActionProbeSettings(store:store)
                        TimingSettings(log:store.timings,export:store.exportTimings)
                    } else {
                        HistorySettings(store:store)
                        Section(L("このMacのデータ")) {
                            Text(L("タブの状態は自動保存されます。ファイルへの書き出し・読み込みはこちらから。")).font(.callout)
                            Button(L("保存フォルダを開く")){NSWorkspace.shared.activateFileViewerSelecting([store.directory])}
                            Button(L("設定を書き出す…")){store.exportSettings()}
                            Button(L("設定を読み込む…")){store.importSettings()}
                        }
                    }
                }.formStyle(.grouped)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(width:800,height:650).background(Color(nsColor:.windowBackgroundColor))
            .onChange(of:store.session.theme){_,_ in store.applyTheme();store.changed()}
            .onChange(of:store.session.sidebarPosition){_,_ in store.changed()}
            .onChange(of:store.session.sidebarMode){_,_ in store.changed()}
            .sheet(item:$editingProfile){profile in ProfileEditor(store:store,draft:profile)}
    }
}

struct ProfileEditor:View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store:BrowserStore
    @State var draft:LoginProfile
    @State private var sites:[String]=[]
    @State private var loading=true
    @State private var confirmingDelete=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(L("ログイン環境")).font(.title2.weight(.semibold))
            TextField(L("環境の名前"),text:$draft.name)
            TextField(L("アカウントのメモ（例：仕事用・name@example.com）"),text:$draft.accountNote)
            ProfileUsage(store:store,profileID:draft.id)
            HStack(alignment:.firstTextBaseline) {
                Text(L("保存データがあるサイト")).font(.headline)
                if !loading,!sites.isEmpty {Text("\(sites.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)}
            }
            // A short, framed list: it can hold hundreds of hosts, so it never pushes the buttons away.
            if loading {ProgressView()} else if sites.isEmpty {Text(L("まだ保存データはありません。")).foregroundStyle(.secondary)} else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:4) {
                        ForEach(sites,id:\.self){Text($0).font(.callout).lineLimit(1).truncationMode(.middle).help($0)}
                    }.padding(10)
                }.frame(height:150)
                .background(Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.primary.opacity(0.08)))
            }
            Text(L("この一覧はサイトデータの存在を示します。現在ログイン中であることや、ログインしているユーザー名を示すものではありません。")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("更新")){refresh()}
                Button(L("削除…"),role:.destructive){confirmingDelete=true}
                    .disabled(!store.canDeleteProfile(draft.id))
                    .help(store.canDeleteProfile(draft.id) ? L("このログイン環境と保存データを削除します"):L("使っているアプリタブがあるか、最後のログイン環境のため削除できません"))
                Spacer();Button(L("キャンセル")){dismiss()}.keyboardShortcut(.cancelAction);Button(L("保存")){store.updateProfile(draft);dismiss()}.disabled(draft.name.isEmpty).keyboardShortcut(.defaultAction)}
        }.padding(24).frame(width:540).onAppear{refresh()}
        .confirmationDialog(L("ログイン環境「\(draft.name)」を削除しますか？"),isPresented:$confirmingDelete) {
            Button(L("削除"),role:.destructive){store.deleteProfile(draft.id);dismiss()}
        } message: {Text(L("この環境のCookieやサイトデータも削除され、元に戻せません。"))}
    }
    private func refresh(){loading=true;store.dataStore(draft.id).fetchDataRecords(ofTypes:WKWebsiteDataStore.allWebsiteDataTypes()){records in sites=Array(Set(records.map(\.displayName))).sorted();loading=false}}
}

extension BrowserStore {
    /// Everything that moves to another Mac: the tab configuration, its icons, and the app-wide
    /// preferences. Notion tokens stay in this Mac's Keychain and are never written.
    func makeBackup()->BrowserBackup {
        var icons:[String:Data]=[:]
        func collect(_ name:String?) {
            guard let name,name == URL(fileURLWithPath:name).lastPathComponent else{return}
            icons[name]=try? Data(contentsOf:directory.appendingPathComponent("Icons").appendingPathComponent(name))
        }
        for group in session.workspaces.flatMap({$0.resolvedTabGroups}) {collect(group.iconFile)}
        for w in session.workspaces {collect(w.iconFile)}
        for page in session.workspaces.flatMap(\.pages) {collect(page.tabIconFile)}
        for link in favorites {collect(link.iconFile)}
        return BrowserBackup(session:session,icons:icons,preferences:AppPreferences.current(sites:sites.values))
    }
    func exportSettings(){
        let panel=NSSavePanel();panel.nameFieldStringValue="WorkspaceTabs-browser.json";panel.allowedContentTypes=[.json]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do {try JSONEncoder().encode(makeBackup()).write(to:url,options:.atomic);notify(L("設定を書き出しました"))}
        catch {self.error=error.localizedDescription}
    }
    func importSettings(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.json];guard panel.runModal() == .OK,let url=panel.url else{return}
        do {
            let data=try Data(contentsOf:url);guard data.count<30_000_000 else{throw BrowserSessionError.invalid}
            try importBackup(JSONDecoder().decode(BrowserBackup.self,from:data))
            notify(L("設定を読み込みました"))
        }catch{self.error=error.localizedDescription}
    }
    func importBackup(_ backup:BrowserBackup)throws {
        do {
            _ = try backup.session.validated()
            var importedProfiles:[LoginProfile]=[], importedWorkspaces:[BrowserWorkspace]=[]
            var profileMap:[UUID:UUID]=[:], workspaceMap:[UUID:UUID]=[:]
            for profile in backup.session.profiles {var copy=profile;copy.id=UUID();profileMap[profile.id]=copy.id;importedProfiles.append(copy)}
            let icons=directory.appendingPathComponent("Icons");try FileManager.default.createDirectory(at:icons,withIntermediateDirectories:true)
            for workspace in backup.session.workspaces {
                var copy=workspace;copy.id=UUID();workspaceMap[workspace.id]=copy.id;copy.profileID=profileMap[workspace.profileID]!
                copy.tabGroups=workspace.resolvedTabGroups.map{group in BrowserTabGroup(id:group.id == workspace.id ? copy.id:group.id,name:group.name,iconFile:group.iconFile,profileID:group.profileID.flatMap{profileMap[$0]})}
                copy.visibleTabGroupID=workspace.visibleGroupID == workspace.id ? copy.id:workspace.visibleGroupID
                copy.pages=workspace.pages.map{page in var page=page;page.id=UUID();if page.groupID == workspace.id {page.groupID=copy.id};return page};copy.selectedPageID=copy.pages.first?.id
                copy.iconFile=try importTabIcon(workspace.iconFile,from:backup.icons)
                for j in (copy.tabGroups ?? []).indices {copy.tabGroups![j].iconFile=try importTabIcon(copy.tabGroups![j].iconFile,from:backup.icons)}
                for j in copy.pages.indices {copy.pages[j].tabIconFile=try importTabIcon(copy.pages[j].tabIconFile,from:backup.icons)}
                importedWorkspaces.append(copy)
            }
            var importedFavorites: [FavoriteLink] = []
            for link in backup.session.favorites ?? [] {
                var copy=link;copy.id=UUID();copy.workspaceID=workspaceMap[link.workspaceID] ?? UUID();copy.notionSourceID=nil;copy.notionPageID=nil;copy.notionEditedTime=nil;copy.importKey=nil
                copy.iconFile=try importTabIcon(link.iconFile,from:backup.icons)
                importedFavorites.append(copy)
            }
            guard saveBeforeExit(forceBackup:true) else{throw LVError(L("現在の状態を保存できないため読み込みを中止しました"))}
            session.favorites = favorites + importedFavorites
            session.profiles.append(contentsOf:importedProfiles);session.workspaces.append(contentsOf:importedWorkspaces)
            let rules=(backup.session.linkRules ?? []).compactMap {rule->BrowserLinkRule? in
                guard let wid=workspaceMap[rule.workspaceID] else{return nil}
                var copy=rule;copy.id=UUID();copy.workspaceID=wid
                if rule.groupID == rule.workspaceID {copy.groupID=wid}
                // Imported rules stay off until the user reviews the destination.
                copy.enabled=false;return copy
            }
            if !rules.isEmpty {session.linkRules=(session.linkRules ?? [])+rules}
            if session.selectedWorkspaceID == nil {session.selectedWorkspaceID=session.workspaces.first?.id}
            // App-wide preferences replace this Mac's values; site settings follow their new login environments.
            backup.preferences?.apply(profileMap:profileMap,sites:{[self] in try? sites.set($0)})
            changed()
        }
    }
}
extension BrowserStore {
    /// Puts a saved snapshot in place of the current tabs. Favorites synced with Notion stay; this Mac's
    /// own favorites are replaced when the snapshot carries them (older snapshots do not).
    func replaceWithBackup(_ backup:BrowserBackup)throws {
        var incoming:[FavoriteLink]?=nil
        if let links=backup.session.favorites {
            incoming=try links.map{link in var copy=link;copy.iconFile=try importTabIcon(link.iconFile,from:backup.icons);return copy}
        }
        try restoreTabBackup(backup)
        if let incoming {session.favorites=favorites.filter{$0.notionSourceID != nil}+incoming}
        let profiles=Dictionary(uniqueKeysWithValues:session.profiles.map{($0.id,$0.id)})
        backup.preferences?.apply(profileMap:profiles,sites:{[self] in try? sites.set($0)})
        changed()
    }
}
/// App-wide preferences that live outside the tab configuration. Every field is optional so older
/// backups still load and a missing value leaves this Mac's setting alone.
struct AppPreferences:Codable {
    /// Only the per-site part; checks use it so they never change this Mac's own app-wide settings.
    var sitesOnly:AppPreferences {AppPreferences(sites:sites)}
    var shortcuts:[String:ShortcutBinding]?
    var language:String?
    var idleDiscardEnabled:Bool?
    var idleDiscardMinutes:Int?
    var sites:[SitePreference]?
    @MainActor static func current(sites:[SitePreference])->AppPreferences {
        let defaults=UserDefaults.standard
        return AppPreferences(shortcuts:ShortcutPreferences.shared.overrides,language:AppLocalization.shared.preference.rawValue,
            idleDiscardEnabled:BrowserStore.idleDiscardEnabled,idleDiscardMinutes:defaults.object(forKey:BrowserStore.idleDiscardMinutesKey) as? Int ?? 30,sites:sites)
    }
    @MainActor func apply(profileMap:[UUID:UUID],sites store:(SitePreference)->Void) {
        if let shortcuts {ShortcutPreferences.shared.replaceOverrides(shortcuts)}
        if let language,let value=AppLanguage(rawValue:language) {AppLocalization.shared.preference=value}
        if let idleDiscardEnabled {UserDefaults.standard.set(idleDiscardEnabled,forKey:BrowserStore.idleDiscardEnabledKey)}
        if let idleDiscardMinutes {UserDefaults.standard.set(max(5,idleDiscardMinutes),forKey:BrowserStore.idleDiscardMinutesKey)}
        for value in sites ?? [] {
            guard let profile=profileMap[value.profileID] else{continue}
            store(SitePreference(profileID:profile,origin:value.origin,zoom:value.zoom,microphone:value.microphone,camera:value.camera))
        }
    }
}
struct BrowserBackup:Codable {var session:BrowserSession;var icons:[String:Data];var preferences:AppPreferences?=nil}

/// The app tabs, and the groups inside other app tabs, that sign in with this profile,
/// drawn as small chips in each app tab's own color and icon.
struct ProfileUsage:View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store:BrowserStore
    let profileID:UUID
    private struct Use:Identifiable {let id:String;let workspace:BrowserWorkspace;let group:String?}
    private var uses:[Use] {store.profileUsage(profileID).map{Use(id:$0.workspace.id.uuidString+($0.group?.id.uuidString ?? ""),workspace:$0.workspace,group:$0.group?.name)}}
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(L("使っているアプリタブ")).font(.headline)
            if uses.isEmpty {
                Text(L("この環境を使っているアプリタブはありません。")).foregroundStyle(.secondary).font(.callout)
            } else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:150),spacing:8,alignment:.leading)],alignment:.leading,spacing:8) {
                        ForEach(uses) {use in chip(use)}
                    }
                }.frame(maxHeight:110)
            }
        }
    }
    private func chip(_ use:Use)->some View {
        let ink=Palette.ink(use.workspace.color,preference:use.workspace.textColor)
        return HStack(spacing:6) {
            WorkspaceIcon(store:store,workspace:use.workspace,size:18)
            VStack(alignment:.leading,spacing:0) {
                Text(use.workspace.name).font(.callout.weight(.medium)).lineLimit(1)
                if let group=use.group {Text(L("グループ「\(group)」のみ")).font(.caption2).opacity(0.8).lineLimit(1)}
            }
        }.padding(.horizontal,8).padding(.vertical,5).frame(maxWidth:.infinity,alignment:.leading)
            .foregroundStyle(ink).background(Palette.color(use.workspace.color),in:RoundedRectangle(cornerRadius:7,style:.continuous))
            .help(use.group.map{L("「\(use.workspace.name)」のグループ「\($0)」がこの環境を使っています")} ?? L("「\(use.workspace.name)」がこの環境を使っています"))
            .accessibilityElement(children:.combine)
    }
}

extension BrowserStore {
    /// App tabs that sign in with a profile: the whole app tab when any of its groups
    /// keeps the app tab's profile, otherwise each group in another app tab that picked it.
    func profileUsage(_ profileID:UUID)->[(workspace:BrowserWorkspace,group:BrowserTabGroup?)] {
        session.workspaces.flatMap {workspace->[(workspace:BrowserWorkspace,group:BrowserTabGroup?)] in
            let groups=workspace.resolvedTabGroups
            var result:[(workspace:BrowserWorkspace,group:BrowserTabGroup?)]=[]
            if workspace.profileID == profileID,groups.isEmpty || groups.contains(where:{workspace.profileID(forGroup:$0.id) == profileID}) {result.append((workspace,nil))}
            if workspace.profileID != profileID {
                for group in groups where group.profileID == profileID {result.append((workspace,group))}
            }
            return result
        }
    }
}
