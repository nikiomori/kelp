import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// "host:<name>": a server at a glance. It shows four meters with the last hour, the busiest processes with whose agent
/// each is, and beside them Kelp's agents there, what still runs in tmux, the ports and the projects. It is read every
/// 2 s while it's on screen (`WatchTopic.hostDetail`); htop is a button away for the rest. "host:" is this Mac: the
/// same page, read here, with Activity Monitor for the rest and no files, connection or tmux.
@MainActor
func serverTab(uri: String, app: AppModel) -> KelpKit.TabContent {   // not SwiftUI's
    let host = TabURI.body(uri)
    return HostedTabContent(
        uri: uri, title: ServerActions.name(host), icon: ServerActions.symbol(host), app: app,
        watching: [(.hostDetail, host)],
        ServerView(app: app, host: host))
}

struct ServerView: View {
    let app: AppModel, host: String
    /// The last hour's readings: what the daemon kept, then each reading pushed while the tab is open.
    @State private var history: [HostStats.Sample] = []
    @State private var dialing = false
    /// The files' view, from when they first show: the tree and its file stay while the overview shows.
    @State private var files: ServerFiles?

    private var showsFiles: Bool { !host.isEmpty && app.part { ServerPages() }.files.contains(host) }
    private var stats: HostStats? { app.latest(HostEvent.self, host)?.stats }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // Files once read stay when the connection goes.
            if showsFiles, let files, stats?.connected == true || !files.tree.isEmpty {
                ServerFilesPage(files: files, stats: stats)
            } else if let stats, stats.connected {
                ServerDetail(app: app, host: host, stats: stats, history: history)
            } else if stats == nil || dialing {
                LoadingLine(host.isEmpty ? String(localized: "Reading This Mac…") : String(localized: "Connecting…"))
                    .offset(y: -Metrics.emptyLift).frame(
                        maxWidth: .infinity, maxHeight: .infinity)
            } else {
                offline
            }
        }
        .onAppear { dial() }
        .onChange(of: showsFiles, initial: true) { _, shows in
            if shows, files == nil { files = ServerFiles(app: app, host: host, connect: dial) }
        }
        .task(id: host) {
            let kept = await app.quiet(HostHistoryRead(host: host)) ?? []
            history = kept + history.filter { $0.at > (kept.last?.at ?? 0) }
        }
        .onChange(of: stats) { _, s in remember(s) }
    }

    private var header: some View {
        ContentBar {
            Text(ServerActions.name(host)).font(.ui(TextSize.body, weight: .semibold)).layoutPriority(1)
            if !host.isEmpty {
                HStack(spacing: Metrics.inset) {
                    page(String(localized: "Overview"), files: false)
                    page(String(localized: "Files"), files: true)
                }
                .padding(.horizontal, Metrics.gapTight).layoutPriority(1)
            }
            // A sentence is cut at its end, never in its middle.
            Text(facts).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            if let stats, stats.connected { notices(stats).font(.ui(TextSize.caption)).layoutPriority(1) }
            Spacer(minLength: 8)
            Button(String(localized: "Terminal")) { ServerActions.runOnServer(app, host) }
            if host.isEmpty {
                Button(String(localized: "Activity Monitor")) { ServerActions.openActivityMonitor() }
                MoreMenu {
                    Button(String(localized: "Add Project…")) { app.extensions.run("workspace.addProject") }
                }
            } else {
                Button("htop") { ServerActions.openHtop(app, host) }
                serverMenu
            }
        }
    }

    /// The machine's system, cores and time up; this Mac says nothing before its first reading (the page says it).
    private var facts: String { stats == nil && host.isEmpty ? "" : serverLine(stats) }

    private var serverMenu: some View {
        MoreMenu {
            Button(String(localized: "Add Project on \(host)…")) { app.workbench.addProject(onServer: host) }
            if stats?.connected == true {
                Button(String(localized: "Disconnect…")) { ServerActions.disconnectServer(app, host) }
            }
            Divider()
            Button(String(localized: "Copy Host")) {
                copyText(host)
            }
        }
    }

    /// A page's name in the bar: the one on show is underlined, as tabs are.
    private func page(_ name: String, files: Bool) -> some View {
        Button {
            ServerPages.show(app, host, files: files)
        } label: {
            Text(name).font(.ui(TextSize.body)).foregroundStyle(showsFiles == files ? .primary : .secondary)
                .overlay(alignment: .bottom) {
                    Rectangle().frame(height: Metrics.underline).offset(y: Metrics.underline)
                        .opacity(showsFiles == files ? 1 : 0)
                }
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .accessibilityAddTraits(showsFiles == files ? .isSelected : [])
    }

    /// Shown when the server is not connected, or couldn't be: why, in ssh's words, and the way back.
    private var offline: some View {
        let error = stats?.error
        return EmptyState(
            error == nil ? String(localized: "Not Connected to \(host)") : String(localized: "Can’t Reach \(host)"),
            symbol: error == nil ? "server.rack" : "exclamationmark.triangle", fix: error
        ) {
            Text(
                error == nil
                    ? String(localized: "Kelp connects when you ask: it doesn’t dial a machine by itself.")
                    : String(localized: "Check that the machine is on and on this network, then try again."))
        } actions: {
            Button(error == nil ? String(localized: "Connect") : String(localized: "Try Again")) { dial() }
                .keyboardShortcut(.defaultAction)
            Button(String(localized: "Open Terminal")) { ServerActions.runOnServer(app, host) }
        }
    }

    /// Opens the shared connection (the watch only reads over one that's open), then has the watch read now. The first
    /// reading comes as every other does, pushed.
    private func dial() {
        guard !dialing else { return }
        dialing = true
        Task {
            if await app.quiet(HostStatsRead(host: host, connect: true)) != nil { app.watchAgain(.hostDetail, host) }
            dialing = false
        }
    }

    /// Adds a pushed reading to the hour. A reading within a second of the last is the same one the daemon kept a
    /// moment ago.
    private func remember(_ stats: HostStats?) {
        guard let stats, stats.connected else { return }
        let now = Date().timeIntervalSince1970
        guard now - (history.last?.at ?? 0) >= 1 else { return }
        let sample = HostStats.Sample(
            at: now, cpu: stats.cpu.map { $0 / 100 },
            memory: HostStats.percent(stats.memory, stats.memoryTotal).map { Double($0) / 100 },
            received: stats.network?.received, sent: stats.network?.sent)
        history = history.filter { now - $0.at < 3600 } + [sample]
    }

    /// What wants a look and no reading shows, beside the facts: services that failed, in red, each with its status a
    /// click away, and a restart asked for, in orange. (A strained reading is orange where it stands.)
    @ViewBuilder private func notices(_ stats: HostStats) -> some View {
        let failed = stats.failedUnits ?? []
        ForEach(failed.prefix(2), id: \.self) { unit in
            Button(String(localized: "\(unit) failed")) {
                ServerActions.runOnServer(
                    app, host, command: "systemctl status --no-pager -n 50 \(ShellQuote.word(unit))", title: unit)
            }
            .buttonStyle(PointerButtonStyle())
            .foregroundStyle(Color.textRed)
            .help(String(localized: "Show Status"))
        }
        if failed.count > 2 {
            Text("and \(failed.count - 2) more").foregroundStyle(.secondary)
                .help(failed.dropFirst(2).joined(separator: "\n"))
        }
        if stats.rebootRequired == true {
            Text("Reboot required").foregroundStyle(Color.textOrange)
                .help(String(localized: "An update asks for a restart (/run/reboot-required)."))
        }
    }
}
