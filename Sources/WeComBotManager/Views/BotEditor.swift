import SwiftUI

struct BotEditor: View {
    @Binding var profile: BotProfile
    let store: WorkspaceStore
    let onDelete: () -> Void
    @State private var confirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: profile.kind.icon)
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name.isEmpty ? "未命名机器人" : profile.name).font(.title2.bold())
                    Text("AI 后端").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("删除", role: .destructive) { confirmingDelete = true }
                Button("保存") { store.save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(22)
            Divider()

            Form {
                Section("基本设置") {
                    TextField("名称", text: $profile.name)
                    Picker("后端", selection: $profile.kind) {
                        ForEach(BackendKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                }

                switch profile.kind {
                case .openMausBot: openMausBotFields
                case .codex: codexFields
                case .custom: customFields
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .confirmationDialog("删除这个本地机器人配置？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除机器人", role: .destructive, action: onDelete)
        }
    }

    private var openMausBotFields: some View {
        Section("OpenMausBot") {
            LabeledContent("连接") {
                Text(store.openMausBotStatus).foregroundStyle(.secondary)
            }
            HStack {
                Button("查看机器人和频道") { Task { await store.refreshOpenMausBot() } }
                Button("授权发消息") { Task { await store.linkOpenMausBot() } }
                    .disabled(store.linking)
                Button("打开应用") { store.openMausBotApp() }
            }
            if !store.targets.isEmpty {
                Menu {
                    ForEach(store.targets) { target in
                        Button {
                            profile.target = target.id
                            profile.targetType = target.type
                            store.save()
                        } label: {
                            Label(target.name, systemImage: target.type == .room ? "number" : "person.crop.circle")
                        }
                    }
                } label: {
                    Text(store.targets.first(where: { $0.id == profile.target })?.name ?? "从已发现的目标中选择")
                }
            }
            Picker("目标格式", selection: $profile.targetType) {
                ForEach(TargetType.allCases) { type in Text(type.title).tag(type) }
            }
            TextField("机器人或频道", text: $profile.target)
            Text("同一聊天会继续使用已有会话，不同聊天各有独立上下文。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var codexFields: some View {
        Section("Codex") {
            TextField("可执行文件", text: $profile.executable)
            TextField("模型（可选）", text: $profile.target, prompt: Text("使用 Codex 的默认模型"))
            TextField("工作目录（可选）", text: $profile.workingDirectory)
            Text("使用本机 Codex 登录状态。这个预设按只读模式运行。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var customFields: some View {
        Section("自定义 CLI") {
            TextField("可执行文件", text: $profile.executable, prompt: Text("/opt/homebrew/bin/your-agent"))
            TextField("工作目录（可选）", text: $profile.workingDirectory)
            Picker("消息输入", selection: $profile.inputMode) {
                ForEach(InputMode.allCases) { input in Text(input.title).tag(input) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("参数（每行一项）").font(.subheadline)
                TextEditor(text: $profile.arguments)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 90)
                    .accessibilityLabel("命令参数")
                if profile.inputMode == .arg {
                    Text("用 {prompt} 放置收到的企微消息。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
