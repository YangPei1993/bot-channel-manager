import SwiftUI

private enum Selection: Hashable {
    case bot(UUID), channel(UUID), localCLIs
}

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @State private var selection: Selection?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("机器人") {
                    ForEach(store.workspace.profiles) { profile in
                        Label(profile.name, systemImage: profile.kind.icon)
                            .tag(Selection.bot(profile.id))
                    }
                }
                Section("渠道") {
                    ForEach(store.workspace.channels) { channel in
                        Label(channel.name, systemImage: channel.platform.icon)
                            .badge(store.statuses[channel.id] == "已连接" ? Text("在线") : nil)
                            .tag(Selection.channel(channel.id))
                    }
                }
                Section("工具") {
                    Label("本机 CLI", systemImage: "terminal")
                        .tag(Selection.localCLIs)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 225)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Menu {
                        Button("添加机器人", systemImage: "person.badge.plus") {
                            selection = .bot(store.addBot())
                        }
                        Section("添加渠道") {
                            ForEach(ChannelPlatform.allCases) { platform in
                                Button(platform.title, systemImage: platform.icon) {
                                    selection = .channel(store.addChannel(platform))
                                }
                            }
                        }
                    } label: {
                        Label("添加", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        } detail: {
            VStack(spacing: 0) {
                detail
                if !store.notice.isEmpty {
                    Divider()
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                        Text(store.notice)
                            .font(.callout)
                            .textSelection(.enabled)
                        Spacer()
                        Button("关闭提示", systemImage: "xmark") { store.notice = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
            }
        }
        .task {
            if selection == nil, let first = store.workspace.profiles.first {
                selection = .bot(first.id)
            }
            async let openMaus: Void = store.refreshOpenMausBot()
            await store.refreshCLIs()
            await openMaus
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .bot(let id):
            if let index = store.workspace.profiles.firstIndex(where: { $0.id == id }) {
                BotEditor(profile: $store.workspace.profiles[index], store: store, onDelete: {
                    if store.deleteBot(id) { selection = nil }
                })
                .id(id)
            }
        case .channel(let id):
            if let index = store.workspace.channels.firstIndex(where: { $0.id == id }) {
                ChannelEditor(channel: $store.workspace.channels[index], store: store, onDelete: {
                    store.deleteChannel(id)
                    selection = nil
                })
                .id(id)
            }
        case .localCLIs:
            LocalCLIView(store: store, onAdd: { selection = .bot(store.addBot($0)) })
        case nil:
            ContentUnavailableView("选择机器人或渠道", systemImage: "sidebar.left")
        }
    }
}
