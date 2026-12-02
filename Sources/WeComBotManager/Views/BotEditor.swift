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
                case .codex, .claude, .gemini, .opencode, .cursor:
                    if let option = AgentCLI.option(for: profile.kind) { cliFields(option) }
                case .custom: customFields
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .onChange(of: profile.kind) { _, kind in
            profile.executable = ""
            profile.target = kind == .openMausBot ? "MausBot" : ""
            profile.targetType = .name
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

    private func cliFields(_ option: AgentCLI) -> some View {
        let detected = store.detectedCLIs[option.kind]
        return Section(option.kind.title) {
            LabeledContent("检测结果") {
                Text(detected.map { "已检测到 \($0.version)" }
                    ?? (store.scanningCLIs ? "正在检测…" : "未检测到"))
                    .foregroundStyle(.secondary)
            }
            TextField("可执行文件（可选）", text: $profile.executable,
                      prompt: Text(detected?.path ?? "留空时使用自动检测路径"))
            TextField("模型（可选）", text: $profile.target, prompt: Text("使用 CLI 的默认模型"))
            TextField("工作目录（可选）", text: $profile.workingDirectory)
            HStack {
                Button("重新检测") { Task { await store.refreshCLIs() } }
                    .disabled(store.scanningCLIs)
                if detected == nil, option.package != nil {
                    Button(store.installingCLIs.contains(option.kind) ? "安装中…" : "安装 CLI") {
                        Task { await store.installCLI(option) }
                    }
                    .disabled(store.installingCLIs.contains(option.kind) || store.scanningCLIs)
                }
                Link("官方安装说明", destination: option.guide)
            }
            Text("使用本机 CLI 登录状态。预设使用\(option.mode)。若 CLI 要求信任工作目录，可先在所选目录交互启动并确认。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(option.setupCommand(executable: profile.executable.trimmed.isEmpty ? detected?.path : profile.executable.trimmed))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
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
