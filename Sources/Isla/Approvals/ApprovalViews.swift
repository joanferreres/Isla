import AppKit
import SwiftUI
import Combine
import IslandCore

private struct ApprovalCard: View {
    @ObservedObject var center: ApprovalCenter
    /// Buttons wake up a moment after a card appears, so a click already under way cannot approve it.
    @State private var armed: UUID?
    let openApp: (AlertSource) -> Void
    let openUsage: () -> Void

    var body: some View {
        if let request = center.pending.first {
            card(request)
                .task(id: request.id) {
                    try? await Task.sleep(for: .milliseconds(700))
                    if !Task.isCancelled { armed = request.id }
                }
        } else if let question = center.question {
            questionCard(question)
        } else if let alert = center.usageAlert {
            usageCard(alert)
        }
    }

    private func usageCard(_ alert: UsageAlert) -> some View {
        let tint = Color(red: alert.source.rgb.r, green: alert.source.rgb.g, blue: alert.source.rgb.b)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.67percent").foregroundStyle(tint)
                Text(UsageAlertText.title(alert)).font(.headline)
                Spacer()
            }
            Text(UsageAlertText.detail(alert)).font(.callout).fixedSize(horizontal: false, vertical: true)
            ProgressView(value: min(1, max(0, alert.usedPercent / 100))).tint(tint)
            HStack {
                Button("Cerrar") { center.dismissUsageAlert() }
                Spacer()
                Button("Ver uso") { openUsage(); center.dismissUsageAlert() }
            }
        }
        .padding(14)
        .frame(width: 440)
        .background(.black, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tint, lineWidth: 1.5))
        .environment(\.colorScheme, .dark)
    }

    private func questionCard(_ question: AgentQuestion) -> some View {
        let tint = Color(red: question.source.rgb.r, green: question.source.rgb.g, blue: question.source.rgb.b)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 9, height: 9)
                Text("\(question.source.title) te pregunta").font(.headline)
                Spacer()
            }
            Text(question.text).font(.callout).lineLimit(6).fixedSize(horizontal: false, vertical: true)
            if !question.options.isEmpty {
                VStack(spacing: 6) {
                    ForEach(question.options, id: \.self) { option in
                        Button { center.answer(question, with: option) } label: {
                            Text(option).lineLimit(2).frame(maxWidth: .infinity, minHeight: 24)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(option == question.options.first ? tint : .gray.opacity(0.35))
                        // Same guard as permissions: a click already under way must not answer.
                        .disabled(center.answering || armed != question.id)
                    }
                }
                .task(id: question.id) {
                    try? await Task.sleep(for: .milliseconds(700))
                    if !Task.isCancelled { armed = question.id }
                }
            }
            if center.answering {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Contestando en Claude…").font(.caption).foregroundStyle(.secondary) }
            } else if let problem = center.answerProblem {
                Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                if center.needsAccessibility {
                    Button { center.grantAccessibility() } label: {
                        Label("Dar permiso de Accesibilidad", systemImage: "hand.raised.fill").frame(maxWidth: .infinity, minHeight: 24)
                    }
                    .buttonStyle(.borderedProminent).tint(.orange)
                }
            }
            HStack {
                Button("Cerrar") { center.dismissQuestion() }
                Spacer()
                Button("Abrir \(question.source.title)") { openApp(question.source); center.dismissQuestion() }
            }
        }
        .padding(14)
        .frame(width: 440)
        .background(.black, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tint, lineWidth: 1.5))
        .environment(\.colorScheme, .dark)
    }

    private func card(_ request: ApprovalRequest) -> some View {
        let tint = Color(red: request.source.rgb.r, green: request.source.rgb.g, blue: request.source.rgb.b)
        let lines = request.displayDetail.split(separator: "\n", omittingEmptySubsequences: false).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 9, height: 9)
                Text("\(request.source.title) pide permiso").font(.headline)
                Spacer()
                if center.pending.count > 1 {
                    Text("+\(center.pending.count - 1) en espera").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text([request.tool, request.project].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            ScrollView {
                Text(request.displayDetail)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 112)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .id(request.id)
            if lines > 7 || request.displayDetail.count > 420 {
                Text("Es largo: desplázate para leerlo entero antes de permitirlo.").font(.caption2).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                Button("Decidir en la app") { center.resolve(request.id, nil) }
                Spacer()
                Button("Denegar", role: .destructive) { center.resolve(request.id, .deny) }
                    .disabled(armed != request.id)
                Button("Permitir") { center.resolve(request.id, .allow) }
                    .buttonStyle(.borderedProminent).tint(tint)
                    .disabled(armed != request.id)
            }
        }
        .padding(14)
        .frame(width: 440)
        .background(.black, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tint, lineWidth: 1.5))
        .environment(\.colorScheme, .dark)
    }
}

/// A small panel under the notch, shown only while a request is waiting. It never takes focus.
@MainActor final class ApprovalPanelController {
    private let center: ApprovalCenter
    private var panel: NSPanel?
    private var subscription: AnyCancellable?
    private var resize: AnyCancellable?
    private let openApp: (AlertSource) -> Void
    private let openUsage: () -> Void

    init(center: ApprovalCenter, openApp: @escaping (AlertSource) -> Void = { _ in }, openUsage: @escaping () -> Void = {}) {
        self.center = center
        self.openApp = openApp
        self.openUsage = openUsage
        // A waiting permission always takes the panel over a question, and a question over a limit warning.
        subscription = center.$pending.combineLatest(center.$question, center.$usageAlert).map { $0.first?.id ?? $1?.id ?? $2?.id }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in
                guard let self else { return }
                if id == nil { self.panel?.orderOut(nil) } else { self.show() }
            }
        // The card grows when it has something to say.
        resize = center.$answering.combineLatest(center.$answerProblem).dropFirst()
            .debounce(for: .milliseconds(60), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in if self?.panel?.isVisible == true { self?.show() } }
    }

    private func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        let mouse = NSEvent.mouseLocation
        guard let content = panel.contentView,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY) - 16
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = IslandHostingView(rootView: ApprovalCard(center: center, openApp: openApp, openUsage: openUsage))
        return panel
    }
}

/// Ajustes → IA: one switch per app that supports answering its prompts.
struct ApprovalSettings: View {
    let preview: () -> Void
    let enabled: Bool
    @Binding var questions: Bool
    private let installer = ApprovalHookInstaller()
    @State private var claude = false
    @State private var codex = false
    @State private var error: String?
    @State private var warnings: [String] = []

    var body: some View {
        Section {
            Toggle("Aprobar permisos de Claude Code desde Isla", isOn: binding(.claude, $claude))
            Toggle("Aprobar permisos de Codex desde Isla", isOn: binding(.codex, $codex))
            Toggle("Mostrar en la isla las preguntas de Claude Code", isOn: $questions)
                .onChange(of: questions) { _, _ in try? installer.set(false, for: .claude, hook: .question) }
            if codex {
                Text("Codex ignora el enganche hasta que lo autorices: abre codex en Terminal, escribe /hooks y confía en el de Isla.")
                    .font(.caption).foregroundStyle(.orange)
            }
            ForEach(warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            Button("Probar permiso", action: preview).disabled(!enabled)
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            Text("Cuando la IA va a pedirte permiso, aparece bajo el notch con lo que quiere hacer. Si no respondes en 90 segundos, Isla está cerrada o eliges «Sin avisos», pregunta la app como siempre. Activar los permisos añade un enganche en sus ajustes (con copia .isla-backup) y se aplica en las sesiones nuevas. Cursor y Antigravity no lo permiten.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Label("Permisos", systemImage: "checkmark.shield") }
        .onAppear { refresh() }
        // The modes are changed outside Isla, so read them again on coming back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        claude = installer.isInstalled(.claude)
        codex = installer.isInstalled(.codex)
        warnings = [(AlertSource.claude, claude), (.codex, codex)]
            .compactMap { source, on in on ? installer.modeWarning(source) : nil }
    }

    private func binding(_ source: AlertSource, _ state: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { state.wrappedValue }, set: { value in
            do { try installer.set(value, for: source); error = nil }
            catch let failure { error = failure.localizedDescription }
            refresh()
        })
    }
}
