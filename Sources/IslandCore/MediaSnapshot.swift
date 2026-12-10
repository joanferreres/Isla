import Foundation
public enum MediaSource:String,Codable,CaseIterable,Sendable {
 case appleMusic,spotify
 public var title:String { switch self { case .appleMusic:"Apple Music";case .spotify:"Spotify" } }
 public var symbol:String { switch self { case .appleMusic:"music.note";case .spotify:"waveform.circle.fill" } }
 public var bundleID:String { switch self { case .appleMusic:"com.apple.Music";case .spotify:"com.spotify.client" } }
 /// Which app the notch's play button wakes when nothing is playing: the one chosen in
 /// Ajustes, or on "Automática" the last one that actually played (Apple Music if none yet).
 public static func resumeTarget(preference:MusicSourcePreference,lastPlayed:MediaSource?) -> MediaSource {
  switch preference {
  case .appleMusic:.appleMusic
  case .spotify:.spotify
  case .automatic:lastPlayed ?? .appleMusic
  }
 }
}
public struct MediaSnapshot:Codable,Equatable,Sendable {
 public var trackID:String
 public var title:String
 public var artist:String
 public var playing:Bool
 public var position:Double
 public var duration:Double
 public var source:MediaSource
 /// Apple Music `genre` when the library provides one (empty for many streams).
 public var genre:String
 public init(trackID:String,title:String,artist:String,playing:Bool,position:Double,duration:Double,genre:String="",source:MediaSource = .appleMusic) {
  self.trackID=trackID;self.title=title;self.artist=artist;self.playing=playing;self.position=position;self.duration=duration;self.genre=genre;self.source=source
 }
 enum CodingKeys:String,CodingKey { case trackID,title,artist,playing,position,duration,genre,source }
 public init(from decoder:Decoder) throws {
  let c=try decoder.container(keyedBy:CodingKeys.self)
  trackID=try c.decode(String.self,forKey:.trackID)
  title=try c.decode(String.self,forKey:.title)
  artist=try c.decode(String.self,forKey:.artist)
  playing=try c.decode(Bool.self,forKey:.playing)
  position=try c.decode(Double.self,forKey:.position)
  duration=try c.decode(Double.self,forKey:.duration)
  genre=try c.decodeIfPresent(String.self,forKey:.genre) ?? ""
 source=try c.decodeIfPresent(MediaSource.self,forKey:.source) ?? .appleMusic
 }
}
public enum MediaCommand:Sendable { case previous,playPause,play,pause,next,cue(seconds:Double) }
public struct MediaState {
 public private(set) var snapshot:MediaSnapshot?
 public private(set) var artworkData:Data?
 public init() {}
 /// Swap identity. Optional `primedArtwork` keeps the platter from flashing empty when the
 /// changer/cache already knows the cover for the landing track.
 public mutating func update(_ snapshot:MediaSnapshot?, primedArtwork:Data?=nil) {
  if self.snapshot?.trackID != snapshot?.trackID {
   artworkData = primedArtwork
  }
  self.snapshot=snapshot
  if let primedArtwork, let id=snapshot?.trackID, self.snapshot?.trackID == id {
   artworkData = primedArtwork
  }
 }
 public mutating func acceptArtwork(_ data:Data,for trackID:String) -> Bool { guard snapshot?.trackID == trackID else { return false }; artworkData=data;return true }
}
