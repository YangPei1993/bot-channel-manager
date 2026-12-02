import SwiftUI

struct LocalCLIView: View {
    let store: WorkspaceStore
    let onAdd: (BackendKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "terminal")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("本机 CLI").font(.title2.bold())
                    Text("检测命令行工具，或安装缺失的后端。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(store.scanningCLIs ? "检测中…" : "重新检测", systemImage: "arrow.clockwise") {
                    Task { await store.refreshCLIs() }
                }
                .disabled(store.scanningCLIs)
            }
            .padding(22)
            Divider()
            Form {
                ForEach(AgentCLI.supported) { option in
                    Section(option.kind.title) { details(for: option) }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private func details(for option: AgentCLI) -> some View {
        let cli = store.detectedCLIs[option.kind]
        let installing = store.installingCLIs.contains(option.kind)
        LabeledContent("状态") {
            if let cli {
                Label(cli.version, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Text(installing ? "安装中…" : store.scanningCLIs ? "正在检测…" : "未检测到")
                    .foregroundStyle(.secondary)
            }
        }
        if let cli {
            LabeledContent("路径") {
                Text(cli.path)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            LabeledContent("终端登录") {
                Text(option.setupCommand(executable: cli.path))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        HStack(spacing: 12) {
            if cli != nil {
                Button("添加为机器人") { onAdd(option.kind) }
            } else if option.package != nil {
                Button(installing ? "安装中…" : "安装 CLI") {
                    Task { await store.installCLI(option) }
                }
                .disabled(installing || store.scanningCLIs)
            }
            Link("官方安装说明", destination: option.guide)
        }
    }
}
