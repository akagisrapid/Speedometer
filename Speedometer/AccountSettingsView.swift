import SwiftUI

struct AccountSettingsView: View {

    @Environment(ATAccount.self) private var account

    @AppStorage("speedUnit") private var unitRaw: String = SpeedUnit.deviceDefault.rawValue

    @State private var identifier = ""
    @State private var appPassword = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Picker(String(localized: "速度の単位"), selection: $unitRaw) {
                    ForEach(SpeedUnit.allCases) { Text($0.symbol).tag($0.rawValue) }
                }
            }

            if let session = account.session {
                signedInSection(session)
            } else {
                signInSection
            }

            publishingPolicySection

            Section {
                Text(String(localized: "駅データ出典: 国土数値情報（鉄道データ）国土交通省"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(String(localized: "設定"))
    }

    // MARK: サインイン済み

    private func signedInSection(_ session: ATSession) -> some View {
        Section {
            LabeledContent(String(localized: "ハンドル"), value: "@\(session.handle)")
            LabeledContent(String(localized: "サーバー"), value: session.pds.host() ?? session.pds.absoluteString)
            Button(String(localized: "サインアウト"), role: .destructive) {
                Task { await account.signOut() }
            }
        } header: {
            Text(String(localized: "AT Protocol アカウント"))
        } footer: {
            Text(String(localized: "サインアウトしても、公開済みの記録は残ります。"))
        }
    }

    // MARK: 未サインイン

    private var signInSection: some View {
        Section {
            TextField(String(localized: "ハンドル（例: name.bsky.social）"), text: $identifier)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)

            SecureField(String(localized: "アプリパスワード"), text: $appPassword)
                .textContentType(.password)

            Button {
                signIn()
            } label: {
                HStack {
                    Text(String(localized: "サインイン"))
                    if isWorking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(identifier.isEmpty || appPassword.isEmpty || isWorking)

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Link(String(localized: "アプリパスワードを作成する"),
                 destination: ATConfig.appPasswordSettings)
        } header: {
            Text(String(localized: "AT Protocol アカウント"))
        } footer: {
            Text(String(localized: "Bluesky などの AT Protocol アカウントで記録を公開できます。通常のパスワードではなく、このアプリ専用のアプリパスワードを作って入力してください。速度計と記録はサインインしなくても使えます。"))
        }
    }

    // MARK: 公開の方針

    private var publishingPolicySection: some View {
        Section {
            Label {
                Text(String(localized: "AT Protocol に公開した記録は誰でも見られます。公開を取り消しても、すでに他のサービスが取得した複製は消せません。"))
            } icon: {
                Image(systemName: "globe")
            }
            Label {
                Text(String(localized: "経路は公開するときに、そのまま・始点と終点の周囲を削る・含めない から選べます。最初は、電車・新幹線はそのまま、自転車・バイク・車は削る設定になっています。"))
            } icon: {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            }
            Label {
                Text(String(localized: "メモと写真は公開しません。"))
            } icon: {
                Image(systemName: "lock")
            }
        } header: {
            Text(String(localized: "公開について"))
        }
        .font(.footnote)
    }

    private func signIn() {
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                try await account.signIn(identifier: identifier, appPassword: appPassword)
                appPassword = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
