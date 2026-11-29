import SwiftUI
import IslandCore

/// Saved equalizer per output device.
@MainActor final class SoundProfileStore: ObservableObject {
    static let shared = SoundProfileStore()
    private static let key = "soundProfiles"
    private let defaults: UserDefaults
    @Published private(set) var profiles: SoundProfiles

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profiles = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SoundProfiles.self, from: $0) } ?? SoundProfiles()
    }

    /// The profile for a device now in use. Outputs without an identifier are not remembered.
    func use(_ output: MusicAudioOutput, adaptiveByDefault: Bool) -> SoundProfile? {
        guard !output.uid.isEmpty else { return nil }
        let profile = profiles.use(id: output.uid, name: output.name, adaptiveByDefault: adaptiveByDefault)
        save()
        return profile
    }

    func update(_ id: String, _ change: (inout SoundProfile) -> Void) {
        let before = profiles
        profiles.update(id, change)
        if profiles != before { save() }
    }

    func remove(_ id: String) { profiles.remove(id); save() }

    /// The detected output, corrected by what the user said it is.
    func corrected(_ output: MusicAudioOutput) -> MusicAudioOutput {
        guard let kind = profiles[output.uid]?.kind.flatMap(MusicAudioOutputKind.init) else { return output }
        var output = output
        output.kind = kind
        return output
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: Self.key) }
    }
}

extension MusicAudioOutputKind {
    static let choices: [Self] = [.builtInSpeakers, .bluetoothSpeaker, .headphones, .airPods, .other]
    var title: String {
        switch self {
        case .builtInSpeakers: "Altavoces pequeños"
        case .bluetoothSpeaker: "Altavoz Bluetooth"
        case .headphones, .bluetooth: "Auriculares"
        case .airPods: "AirPods"
        case .other: "Otro (sin corrección)"
        }
    }
}

/// Ajustes → Módulos: what Isla remembers for each device.
struct SoundProfilesSettings: View {
    @ObservedObject private var store = SoundProfileStore.shared
    @ObservedObject private var eq = AdaptiveEQController.shared

    var body: some View {
        Section {
            if store.profiles.all.isEmpty {
                Text("Los dispositivos aparecerán al usarlos con música activada.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.profiles.all.sorted { $0.lastUsed > $1.lastUsed }) { profile in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(profile.name).font(.headline).lineLimit(1)
                        if profile.id == eq.currentDevice {
                            Text("En uso").font(.caption2.weight(.semibold)).foregroundStyle(.green)
                        }
                        Spacer()
                        if profile.id != eq.currentDevice {
                            Button("Olvidar") { store.remove(profile.id) }.buttonStyle(.borderless)
                        }
                    }
                    Text(summary(profile)).font(.caption).foregroundStyle(.secondary)
                    Picker("Tipo", selection: kind(profile)) {
                        Text("Detectar").tag(String?.none)
                        ForEach(MusicAudioOutputKind.choices, id: \.self) { Text($0.title).tag(String?.some($0.rawValue)) }
                    }
                }
            }
            Text("Cada salida recuerda su modo y sus graves, medios y agudos, y se aplican solos al conectarla. Cambia el sonido mientras la usas y quedará guardado. El tipo solo afecta al modo Adaptative.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Label("Perfiles de sonido", systemImage: "hifispeaker") }
    }

    private func summary(_ profile: SoundProfile) -> String {
        if profile.adaptive { return "Adaptative" }
        let flat = SpectrumBalance.Gains(bass: 0, mid: 0, treble: 0)
        if profile.manual == flat { return "Original, sin ecualizar" }
        func text(_ value: Double) -> String { value == 0 ? "0 dB" : String(format: "%+.0f dB", value) }
        return "Graves \(text(profile.manual.bass)) · Medios \(text(profile.manual.mid)) · Agudos \(text(profile.manual.treble))"
    }

    private func kind(_ profile: SoundProfile) -> Binding<String?> {
        Binding(get: { store.profiles[profile.id]?.kind }, set: { value in
            store.update(profile.id) { $0.kind = value }
            eq.deviceKindChanged()
        })
    }
}
