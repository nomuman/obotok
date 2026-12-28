import StoreKit
import SwiftUI

struct HouseView: View {
    let importPhoto: FamilyImport
    @ObservedObject private var home = HouseStore.shared
    @State private var code = ""
    @State private var joining = false
    @State private var creating = false
    @State private var restoring = false
    @State private var leaving = false
    @State private var removing: HouseMember?
    @State private var managing = false
    @State private var showingInvite = false
    @State private var recovering = false
    @State private var change: DeputyChange?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            if home.busy { ProgressView("確認中") }
            if let message = home.message {
                Section {
                    Text(message).font(.seed(.subheadline)).accessibilityAddTraits(.updatesFrequently)
                    Button("再読み込み") { Task { await home.refresh() } }
                }
            }
            if let state = home.state {
                if state.until > 0 { overview(state) }
                if !state.active { plans(state) }
                members(state)
                if state.deputy == home.member || (home.owner && state.recovery != nil) {
                    HouseDeputyPanel(home: home, state: state)
                }
                actions
            } else if home.member == nil {
                introduction
            } else {
                Section {
                    Button("家族の情報を再読み込み") { Task { await home.refresh() } }
                    if home.inaccessible {
                        Button("使えなくなった鍵を削除", role: .destructive) { leaving = true }
                    }
                }
            }
            Section {
                if home.state?.active != false {
                    Link("プライバシーポリシー", destination: ObotokPages.privacy)
                    Link("利用規約", destination: ObotokPages.terms)
                }
                Link("使い方とお問い合わせ", destination: ObotokPages.support)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Paper.page)
        .navigationTitle("家族プラン")
        .navigationBarTitleDisplayMode(.inline)
        .font(.seed(.body))
        .disabled(home.busy || home.sending)
        .interactiveDismissDisabled(home.busy || home.sending)
        .refreshable { await home.refresh() }
        .task { await home.refresh() }
        .task { await home.loadProducts() }
        .sheet(isPresented: $joining, onDismiss: { code = "" }) { joinSheet.privacyCover() }
        .sheet(isPresented: $showingInvite) { inviteSheet.privacyCover() }
        .sheet(isPresented: $recovering) { HouseReturnView(home: home).privacyCover() }
        .alert(item: $change) { choice in
            Alert(title: Text(choice.title), message: Text(choice.detail),
                  primaryButton: .default(Text(choice.action)) {
                    perform { try await home.appoint(choice.target, revision: choice.revision) }
                  }, secondaryButton: .cancel(Text("キャンセル")))
        }
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: phase) { _, phase in
            if phase == .background { code = "" }
        }
        .alert("家族グループを作りますか？", isPresented: $creating) {
            Button("グループを作る") { perform { try await home.start() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("作成は無料です。写真は送りません。ランダムな識別子と暗号化した鍵をCloudflareに登録します。7日以内に誰も契約しないと、グループは削除されます。")
        }
        .alert("家族プランの契約を復元しますか？", isPresented: $restoring) {
            Button("購入を確認して復元") { perform { try await home.restore() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("以前の家族の写真や鍵は戻りません。機種変更の場合は、先にiCloudキーチェーンの同期を確認してください。有効な契約があれば、新しいグループの識別子と暗号化した鍵をCloudflareに登録します。")
        }
        .alert("契約をこの家族に移しますか？", isPresented: $home.transfer) {
            Button("契約を移す") { perform { try await home.movePurchase() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("前の家族では写真を追加できなくなり、90日後に共有写真が削除されます。写真や鍵は新しい家族に移りません。機種変更なら、先にキーチェーンの同期を確認してください。")
        }
        .alert(exitTitle, isPresented: $leaving) {
            Button(exitAction, role: .destructive) { perform { try await home.exit() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text(exitDetail + " Appleのサブスクリプションは自動で解約されません。")
        }
        .alert("メンバーから外しますか？", isPresented: removingBinding, presenting: removing) { member in
            Button("メンバーから外す", role: .destructive) { perform { try await home.remove(member) } }
            Button("キャンセル", role: .cancel) {}
        } message: { member in
            Text("\(member.label)は家族の写真を開けなくなります。これから追加する写真には新しい鍵を使います。各自のObotokに保存した写真は残ります。" + payerWarning(member.id))
        }
    }

    private var removingBinding: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }

    private var exitAction: String {
        if home.inaccessible { return "鍵を削除" }
        return home.owner ? "家族グループを削除" : "グループから抜ける"
    }

    private var exitTitle: String {
        if home.inaccessible { return "鍵を削除しますか？" }
        return home.owner ? "家族グループを削除しますか？" : "家族グループから抜けますか？"
    }

    private func payerWarning(_ member: String?) -> String {
        guard home.paid, let member, home.state?.payer == member else { return "" }
        return " 契約者が抜けると、写真の追加とメンバーの招待が止まります。90日以内にほかのメンバーが契約しなければ、共有写真は削除されます。"
    }

    private var exitDetail: String {
        if home.inaccessible { return "この家族の鍵をキーチェーンと同期先の端末から削除します。元には戻せません。" }
        if home.owner { return "家族全員の共有写真と鍵を削除します。元には戻せません。各自のObotokに保存した写真は残ります。" }
        return "グループから抜けると、家族の写真を開けなくなります。自分が追加した写真はグループに残ります。先に必要な写真を保存し、共有をやめたい写真は削除してください。" + payerWarning(home.member)
    }

    @ViewBuilder private var introduction: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                PaperLabel(title: "家族と写真を共有する", icon: .pocketFamily, size: 40)
                    .font(.seed(.title3, weight: .bold))
                Text("選んだ写真だけを暗号化して共有します。あとからグループに参加した人も、それまでに共有した写真を見られます。")
                    .font(.seed(.subheadline)).lineSpacing(4)
                Button("招待コードで参加") { joining = true }.buttonStyle(PaperButton())
                Button("家族グループを作る") { creating = true }.buttonStyle(PaperButton(outlined: true))
            }.padding(.vertical, 6)
        } footer: {
            Text("グループの作成と参加は無料です。写真を共有するには、作成から7日以内に1人が契約します。6人まで一緒に使えます。")
        }
        Section("家族プランに含まれるもの") {
            Label("家族で合計2GB・5万枚まで", systemImage: "photo.on.rectangle")
            Label("PDF・テキスト書き出し", systemImage: "doc.richtext")
            ForEach(home.offers, id: \.id) { product in
                LabeledContent(product.id == HouseStore.monthly ? "月額" : "年額", value: product.displayPrice)
            }
            if home.loadingProducts { ProgressView() }
            if !home.loadingProducts && home.offers.count < 2 { retryPrices }
        }
        Section("機種変更・購入の復元") {
            Text("まずiCloudキーチェーンの同期を確認してください。写真を開く鍵が戻らない場合、参加者は作成者に再招待を、作成者は指定済みの副管理者に復帰を依頼できます。")
            Text("「購入を復元」で戻るのは契約です。写真や鍵は戻りません。")
            Button("作成者として復帰") { home.message = nil; recovering = true }
            Button("購入を復元") { restoring = true }
            Button("サブスクリプションを管理") { managing = true }
        }.font(.seed(.subheadline))
    }

    @ViewBuilder private func overview(_ state: HouseState) -> some View {
        Section {
            if state.until > 0 {
                NavigationLink {
                    HousePhotos(importPhoto: importPhoto)
                } label: {
                    PaperLabel(title: "家族の写真", icon: .pocketBook, size: 38)
                        .font(.seed(.headline, weight: .bold))
                }
            }
            if home.paid {
                Label("家族プランを利用中", systemImage: "checkmark.circle.fill")
                Text("\(state.end.formatted(date: .abbreviated, time: .shortened))まで有効")
                    .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                if state.rotate { Text(HouseError.rotation.localizedDescription) }
            } else if state.active {
                Text("契約の状態を確認できません。インターネットに接続し、家族の情報を再読み込みしてください。")
            } else {
                Text("契約が終了しました。再契約しない場合、共有写真は\(state.removal.formatted(date: .abbreviated, time: .shortened))に削除されます。それまでに「家族の写真」から必要な写真を保存してください。")
                    .foregroundStyle(Paper.danger)
            }
        }
    }

    @ViewBuilder private func members(_ state: HouseState) -> some View {
        Section {
            if !home.untrusted.isEmpty {
                Text("鍵を確認できないメンバーがいるため、写真の追加と招待を止めています。作成者は「要確認」の人の番号を本人と照合し、該当するメンバーを外してください。")
                    .foregroundStyle(Paper.danger)
            }
            ForEach(state.members) { person in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(person.label).monospacedDigit().font(.seed(.callout, weight: .bold))
                            if person.id == home.member { Text("自分") }
                            if home.untrusted.contains(person.id) { Text("要確認").foregroundStyle(Paper.danger) }
                        }
                        HStack {
                            if person.id == state.owner { Text("作成者") }
                            if person.id == state.deputy { Text("副管理者") }
                            if person.id == state.payer && home.paid { Text("契約者") }
                        }.font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    }
                    Spacer()
                    if home.owner && person.id != home.member {
                        Menu {
                            if person.id == state.deputy {
                                Button("副管理者を解除") { change = DeputyChange(person, state) }
                            } else if home.untrusted.isEmpty && !state.rotate {
                                Button("副管理者に指定") { change = DeputyChange(person, state) }
                            }
                            Button("メンバーから外す", role: .destructive) { removing = person }
                        } label: {
                            Label("管理", systemImage: "ellipsis.circle")
                        }.accessibilityLabel("\(person.label)を管理")
                    }
                }.font(.seed(.footnote))
            }
            if home.owner && state.canInvite && home.untrusted.isEmpty {
                if state.invited {
                    if home.invite != nil {
                        Button("招待コードを送る") { showingInvite = true }
                    }
                    Button("招待を取り消す", role: .destructive) { perform { try await home.withdraw() } }
                } else {
                    Button {
                        perform {
                            try await home.makeInvite()
                            showingInvite = true
                        }
                    } label: {
                        PaperLabel(title: "家族を招待", icon: .pocketInvite)
                    }
                }
            }
        } header: {
            Text("メンバー　\(state.members.count) / 6人")
        } footer: {
            if home.owner && state.members.count > 1 && state.deputy == nil {
                Text("機種変更で鍵が戻らないときは、副管理者が復帰を手伝えます。相手の画面の「自分」と同じ番号を探し、「管理」から「副管理者に指定」を選びます。信頼できる1人だけを指定してください。")
            } else {
                Text("メンバーの番号は、相手の画面の「自分」の番号と見比べてください。新しく参加した人も、過去の写真を見られます。")
            }
        }
    }

    @ViewBuilder private func plans(_ state: HouseState) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                PaperLabel(title: "Obotok 家族プラン", icon: .pocketLock, size: 34)
                    .font(.seed(.title3, weight: .bold))
                Text("1人の契約で6人まで利用できます")
                    .font(.seed(.headline, weight: .bold))
                Text("選んだ写真を暗号化して、家族で合計2GB・5万枚まで共有できます。全員がPDFとテキストを書き出せます。")
                    .font(.seed(.subheadline)).lineSpacing(3)
                Text("月額・年額ともに自動更新です。").font(.seed(.subheadline, weight: .bold))
                ForEach(home.offers, id: \.id) { product in
                    Button {
                        perform { try await home.book(product) }
                    } label: {
                        Text(product.id == HouseStore.monthly ? "月額 \(product.displayPrice) で登録" : "年額 \(product.displayPrice) で登録")
                    }
                    .buttonStyle(PaperButton(outlined: product.id == HouseStore.monthly))
                }
                if home.loadingProducts { ProgressView("App Storeに確認中") }
                if !home.loadingProducts && home.offers.count < 2 { retryPrices }
                Button("購入を復元") { perform { try await home.restore() } }
                    .buttonStyle(.borderless).frame(maxWidth: .infinity, minHeight: 44)
                Text("解約は更新日の24時間前までに「サブスクリプションを管理」から手続きしてください。契約終了後も90日間は写真を見たり保存したりできます。再契約しなければ、その後、共有写真は削除されます。")
                    .font(.seed(.footnote)).foregroundStyle(Paper.soft).lineSpacing(3)
                HStack {
                    Link("利用規約", destination: ObotokPages.terms)
                    Spacer()
                    Link("プライバシーポリシー", destination: ObotokPages.privacy)
                }.font(.seed(.footnote)).underline()
            }.padding(.vertical, 6)
        } footer: {
            if state.until == 0 {
                Text("契約しない場合、この家族グループの有効期限は\(state.removal.formatted(date: .abbreviated, time: .shortened))です。")
            }
        }
    }

    private var retryPrices: some View {
        Button("価格を再読み込み") { Task { await home.loadProducts() } }
    }

    private var actions: some View {
        Section {
            if home.state?.active == true { Button("購入を復元") { perform { try await home.restore() } } }
            Button("サブスクリプションを管理") { managing = true }
            Button(exitAction, role: .destructive) { leaving = true }
        } footer: {
            Text("鍵はキーチェーンに保存します。機種変更の前に同期を確認してください。運営者は鍵を復元できません。")
        }
    }

    private var joinSheet: some View {
        let correction = SharingCodeField.invitation.correction(for: code)
        return NavigationStack {
            Form {
                Section {
                    SecureField("招待コード", text: $code,
                                prompt: Text("OF1で始まる招待コード").foregroundStyle(Paper.soft))
                        .accessibilityLabel("OF1で始まる招待コード")
                        .autocorrectionDisabled().textInputAutocapitalization(.never).textContentType(.oneTimeCode)
                        .privacySensitive()
                } header: { Text("「OF1」で始まる招待コード") }
                footer: { Text("信頼できる家族から届いたコードを貼り付けてください。参加しても自分の写真は送られません。参加用の識別子と暗号化した鍵をCloudflareに登録します。") }
                if let message = correction ?? home.message { Text(message).foregroundStyle(Paper.danger) }
                Button("グループに参加") {
                    let captured = code
                    perform {
                        try await home.start(code: captured)
                        joining = false
                    }
                }.disabled(correction != nil || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || home.busy)
                if home.busy { ProgressView() }
            }
            .navigationTitle("招待で参加").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("閉じる") { joining = false }.disabled(home.busy) }
        }.interactiveDismissDisabled(home.busy)
    }

    private var inviteSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let invite = home.invite {
                        PaperLabel(title: "家族を1人招待", icon: .pocketInvite, size: 40)
                            .font(.seed(.title2, weight: .bold))
                        Text("招待コードを使うと、これまでに共有した写真も見られます。招待する本人だけに送ってください。コードは最長24時間、1回だけ使えます。")
                        ShareLink(item: invite) {
                            PaperLabel(title: "招待コードを送る", icon: .pocketSend)
                        }.buttonStyle(PaperButton())
                        Text("受け取った人は「共有」で「家族プラン」を開き、「招待コードで参加」にコードを貼り付けます。")
                            .font(.seed(.subheadline))
                        Text("送り先を間違えたら、参加前は「招待を取り消す」、参加後は「管理」→「メンバーから外す」を選んでください。保存された写真は相手に残ります。")
                            .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    } else { Text("この招待は終了しました。") }
                }.padding(24)
            }
            .background(Paper.page)
            .toolbar { Button("閉じる") { showingInvite = false } }
        }.presentationDetents([.medium,.large])
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { await home.run(operation) }
    }
}

private struct DeputyChange: Identifiable {
    let id = UUID()
    let target: HouseMember?
    let revision: Int
    let title: String
    let detail: String
    var action: String { target == nil ? "副管理者を解除" : "副管理者に指定" }

    init(_ person: HouseMember, _ state: HouseState) {
        revision = state.revision
        if person.id == state.deputy {
            target = nil
            title = "\(person.label)を副管理者から外しますか？"
            detail = "この人は家族のメンバーに残ります。作成者の復帰手続きが進んでいる場合は取り消します。"
        } else {
            target = person
            title = "\(person.label)を副管理者にしますか？"
            let change = state.deputy == nil ? "" : "現在の副管理者は解除され、進行中の復帰は取り消されます。"
            detail = "この人に、作成者が新しいiPhoneで復帰する際の承認を任せます。承認された人は写真の閲覧やグループの削除ができます。指定する相手の番号を本人に確認してください。" + change
        }
    }
}

private struct HouseDeputyPanel: View {
    @ObservedObject var home: HouseStore
    let state: HouseState
    @State private var confirming = false
    @State private var number = ""

    var body: some View {
        Section("作成者の復帰") {
            if let recovery = state.recovery {
                Text("\(recovery.deadline.formatted(date: .omitted, time: .shortened))まで有効")
                    .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                if home.owner {
                    Text("副管理者が復帰手続きを開始しました。心当たりがなければすぐに取り消し、副管理者の指定を解除してください。")
                } else if recovery.approved {
                    Text("承認しました。作成者に新しいiPhoneで「復帰を完了」を押してもらってください。")
                } else if let invite = home.recoveryInvite, invite.hash == recovery.hash {
                    if recovery.candidate == nil {
                        Text("作成者本人だけに送ります。相手が「作成者として復帰」にコードを入力したら、申請を確認してください。")
                        ShareLink(item: invite.code) { Label("復帰コードを送る", systemImage: "square.and.arrow.up") }
                        Button("申請を確認") { Task { await home.refresh() } }
                    } else {
                        Text("対面か通話で作成者本人だと確認し、相手の新しいiPhoneに表示された8桁の番号を入力してください。メッセージだけで承認しないでください。")
                        SecureField("確認番号", text: $number,
                                    prompt: Text("確認番号（8桁）").foregroundStyle(Paper.soft))
                            .accessibilityLabel("確認番号（8桁）")
                            .keyboardType(.numberPad).textContentType(.oneTimeCode).privacySensitive()
                        Button("作成者の新しいiPhoneを承認") {
                            let entered = number
                            number = ""
                            Task { await home.run { try await home.approveRecovery(entered, hash: recovery.hash) } }
                        }
                        .disabled(number.count != 8 || !number.allSatisfy { $0.isASCII && $0.isNumber })
                    }
                } else {
                    Text("このiPhoneに復帰コードがありません。「復帰を取り消す」を押して、新しいコードを発行してください。")
                }
                Button("復帰を取り消す", role: .destructive) {
                    number = ""
                    Task { await home.run { try await home.cancelRecovery(recovery.hash) } }
                }
            } else {
                Text("あなたは副管理者です。作成者が鍵を失ったときだけ、本人と一緒に手続きしてください。")
                Button("復帰コードを発行") { confirming = true }
                    .disabled(!state.canRecover(home.member) || !home.untrusted.isEmpty)
            }
        }
        .onChange(of: state.recovery?.hash) { _, _ in number = "" }
        .alert("作成者の復帰コードを発行しますか？", isPresented: $confirming) {
            Button("復帰コードを発行（15分間）") { Task { await home.run { try await home.beginRecovery() } } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("本人と確認番号を照合してください。復帰が完了すると、以前の端末の鍵は使えなくなり、グループを削除する権限も新しいiPhoneに移ります。")
        }
    }
}

private struct HouseReturnView: View {
    @ObservedObject var home: HouseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var code = ""
    @State private var pending: HouseRecoveryRequest?
    @State private var closing = false

    var body: some View {
        let correction = SharingCodeField.recovery.correction(for: code)
        NavigationStack {
            Form {
                if let pending {
                    Section {
                        Text(pending.number).font(.largeTitle.monospacedDigit().bold()).privacySensitive()
                            .accessibilityLabel(pending.number.map(String.init).joined(separator: " "))
                        Text("この8桁を対面か通話で副管理者に伝え、「申請を確認」から承認してもらってください。")
                        Button("復帰を完了") {
                            Task {
                                await home.run {
                                    if try await home.finishRecovery(pending) { dismiss() }
                                }
                            }
                        }
                    } header: { Text("本人確認") } footer: {
                        Text("この画面のまま承認を待ち、承認後に「復帰を完了」を押してください。以前の端末の鍵は使えなくなります。")
                    }
                } else {
                    Section {
                        SecureField("復帰コード", text: $code,
                                    prompt: Text("OR1で始まる復帰コード").foregroundStyle(Paper.soft))
                            .accessibilityLabel("OR1で始まる復帰コード")
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .textContentType(.oneTimeCode).privacySensitive()
                        Button("確認番号を表示") {
                            let captured = code
                            Task {
                                await home.run {
                                    pending = try await home.requestRecovery(captured)
                                    code = ""
                                }
                            }
                        }.disabled(correction != nil || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: { Text("「OR1」で始まる復帰コード") }
                    footer: {
                        Text("副管理者に「復帰コードを発行」から送ってもらい、ここに貼り付けます。コードは最長15分、1回だけ使えます。")
                    }
                }
                if let message = correction ?? home.message { Text(message).foregroundStyle(Paper.danger) }
                if home.busy { ProgressView() }
            }
            .disabled(home.busy)
            .navigationTitle("作成者として復帰").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("閉じる") {
                    if pending != nil { closing = true } else { dismiss() }
                }.disabled(home.busy)
            }
            .alert("作成者の復帰を中断しますか？", isPresented: $closing) {
                Button("中断して閉じる", role: .destructive) { dismiss() }
                Button("復帰を続ける", role: .cancel) {}
            } message: {
                Text("再開するには、副管理者に新しい復帰コードを発行してもらう必要があります。")
            }
            .onChange(of: phase) { _, phase in
                if phase == .background { code = "" }
            }
        }.interactiveDismissDisabled(home.busy || pending != nil)
    }
}
