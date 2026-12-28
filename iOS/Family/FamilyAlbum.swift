import SwiftUI

struct FamilyReceiver: View {
    let importPhoto: FamilyImport
    let open: (Destination) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var editing: Bool
    @State private var input = ""
    @State private var received: Data?
    @State private var busy = false
    @State private var message: String?
    @State private var saved: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: editing ? 12 : 18) {
                if let saved {
                    PaperLabel(title: "Obotokに保存しました", icon: .pocketCheck, size: 46)
                        .font(.seed(.title2, weight: .bold))
                    Button("保存した写真を見る") { open(.detail(saved)) }.buttonStyle(PaperButton())
                } else if let received, let photo = UIImage(data: received) {
                    Text("この1枚を保存しますか？").font(.seed(.title2, weight: .bold))
                    PhotoPreviewButton(photo: photo, title: "受け取った写真") {
                        Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 400)
                            .expandBadge().frame(maxWidth: .infinity).privacySensitive()
                    }
                    .disabled(busy)
                    if let message { Text(message).foregroundStyle(Paper.danger) }
                    if busy {
                        ProgressView("保存中").frame(maxWidth: .infinity, minHeight: 58)
                    } else {
                        Button("自分のObotokに保存") { save(received) }.buttonStyle(PaperButton())
                        Button("保存せずに戻る") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                } else {
                    receiver
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, editing ? 12 : 24).disabled(busy)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Paper.ink).tint(Paper.ink)
        .background(Paper.page)
        .navigationTitle("コードで写真を受け取る").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var receiver: some View {
        let correction = SharingCodeField.photo.correction(for: input)
        if !editing {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { PaperIcon(.pocketLetter, size: 48) }
                Text("共有コード").font(.seed(.title2, weight: .bold)).marked(Paper.highlight)
            }
            .accessibilityAddTraits(.isHeader)
        }
        Text("信頼できる相手から届いた「OB1」で始まるコードを貼り付けてください。作成から24時間以内なら、写真を確認してから保存できます。")
            .font(.seed(.callout)).lineSpacing(3)
        let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            SecureField("共有コード", text: $input,
                        prompt: Text("OB1で始まる共有コード").foregroundStyle(Paper.soft))
                .accessibilityLabel("OB1で始まる共有コード")
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(.seed(.callout))
                .focused($editing).submitLabel(.done).onSubmit { editing = false }
                .onChange(of: input) { message = nil }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Paper.sheet, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(editing ? Paper.ink : Paper.soft) }
            if input.isEmpty {
                PasteButton(payloadType: String.self) { values in
                    input = values.first ?? ""
                    editing = false
                }.frame(minHeight: 44)
            } else {
                Button {
                    input = ""
                    editing = false
                } label: {
                    Image(systemName: "xmark.circle.fill").iconTarget(20)
                }.accessibilityLabel("コードを消す")
            }
        }
        if let guidance = correction ?? message { Text(guidance).font(.seed(.callout)).foregroundStyle(Paper.danger) }
        if busy {
            ProgressView("写真を確認中").frame(maxWidth: .infinity, minHeight: 58)
        } else {
            Button("写真を確認する", action: receive)
                .buttonStyle(PaperButton())
                .disabled(correction != nil || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func receive() {
        guard !busy else { return }
        editing = false
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let photo = try await FamilyStore.receive(input)
                guard UIImage(data: photo) != nil else { throw FamilyIssue.image }
                received = photo
                input = ""
            } catch {
                message = (error as? FamilyIssue ?? .network).localizedDescription
            }
        }
    }

    private func save(_ data: Data) {
        guard !busy, saved == nil else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                saved = try await importPhoto(data)
                received = nil
            } catch {
                message = "写真を保存できませんでした。iPhoneの空き容量を確認してください。"
            }
        }
    }
}
