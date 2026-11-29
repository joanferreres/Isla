import Foundation

/// The equalizer remembered for one output device.
public struct SoundProfile: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var adaptive: Bool
    /// Dialled by hand; kept while Adaptative is on so turning it off brings them back.
    public var manual: SpectrumBalance.Gains
    /// Where Adaptative had got to, so it does not start from zero each time.
    public var learned: SpectrumBalance.Gains
    /// A preset in use instead of the knobs, with its curve.
    public var preset: String?
    public var presetBands: [Double]?
    /// The user's word on what the device is; nil = guess.
    public var kind: String?
    public var lastUsed: Date
}

public struct SoundProfiles: Codable, Equatable, Sendable {
    public private(set) var all: [SoundProfile] = []
    static let limit = 30

    public init() {}

    public subscript(id: String) -> SoundProfile? { all.first { $0.id == id } }

    /// The device's profile, created on first use.
    @discardableResult
    public mutating func use(id: String, name: String, adaptiveByDefault: Bool, now: Date = Date()) -> SoundProfile {
        if let index = all.firstIndex(where: { $0.id == id }) {
            all[index].name = name
            all[index].lastUsed = now
            return all[index]
        }
        let flat = SpectrumBalance.Gains(bass: 0, mid: 0, treble: 0)
        let profile = SoundProfile(id: id, name: name, adaptive: adaptiveByDefault, manual: flat, learned: flat, kind: nil, lastUsed: now)
        all.append(profile)
        if all.count > Self.limit, let oldest = all.min(by: { $0.lastUsed < $1.lastUsed }) { remove(oldest.id) }
        return profile
    }

    public mutating func update(_ id: String, _ change: (inout SoundProfile) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
    }

    public mutating func remove(_ id: String) { all.removeAll { $0.id == id } }
}
