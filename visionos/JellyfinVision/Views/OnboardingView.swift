import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var serverInput = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Jellyfin Vision")
                        .font(.largeTitle.bold())
                    Text("连接你的 Jellyfin 媒体服务器")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                if let url = appModel.pendingServerURL, let info = appModel.pendingServerInfo {
                    loginPanel(url: url, info: info)
                } else {
                    serverPanel
                }

                if let error = appModel.errorMessage {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            .padding(48)
            .frame(maxWidth: 680, alignment: .leading)
        }
    }

    private var serverPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("服务器地址")
                .font(.headline)
            TextField("例如 192.168.1.10:8096 或 https://jellyfin.example.com", text: $serverInput)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    connect()
                }
            Button {
                connect()
            } label: {
                if appModel.isBusy {
                    ProgressView()
                } else {
                    Label("连接服务器", systemImage: "network")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(serverInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appModel.isBusy)
        }
    }

    private func loginPanel(url: URL, info: PublicSystemInfo) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(info.ServerName ?? "Jellyfin 服务器")
                    .font(.title2.bold())
                Text(url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !appModel.pendingUsers.isEmpty {
                Text("选择用户")
                    .font(.headline)
                HStack(spacing: 12) {
                    ForEach(appModel.pendingUsers) { user in
                        Button(user.Name) {
                            username = user.Name
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("用户名")
                    .font(.headline)
                TextField("用户名", text: $username)
                    .textFieldStyle(.roundedBorder)
                Text("密码")
                    .font(.headline)
                SecureField("密码", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        signIn()
                    }
            }

            HStack(spacing: 16) {
                Button {
                    signIn()
                } label: {
                    if appModel.isBusy {
                        ProgressView()
                    } else {
                        Label("登录", systemImage: "arrow.right.circle.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appModel.isBusy)

                Button("更换服务器") {
                    appModel.resetPendingServer()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func connect() {
        let input = serverInput
        Task { await appModel.connectServer(input) }
    }

    private func signIn() {
        let name = username
        let pw = password
        Task { await appModel.signIn(username: name, password: pw) }
    }
}
