import AVFoundation

enum Sound: String, CaseIterable {
    case meow, mew, trill, yawn, land

    /// How long the mouth stays open for it, in seconds.
    var mouthTime: Double {
        switch self {
        case .meow: return 0.62
        case .mew: return 0.30
        default: return 0
        }
    }
}

/// Plays the cat's sounds. Players only run while something is audible.
final class SoundBox {
    /// 0 is off.
    var volume = 0.5 { didSet { if volume == 0 { silence() } else if purring { purr?.volume = Float(volume) * 0.8 } } }
    private var clips: [Sound: [AVAudioPlayer]] = [:]
    private var purr: AVAudioPlayer?
    private var purring = false

    /// The recordings are listed in Sounds/CREDITS.md.
    static func file(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds") }

    /// meow1.wav, meow2.wav and so on.
    static func files(of sound: Sound) -> [URL] {
        var found: [URL] = []
        while let url = file("\(sound.rawValue)\(found.count + 1)") { found.append(url) }
        return found
    }

    init() {
        DispatchQueue.global(qos: .utility).async {
            var ready: [Sound: [AVAudioPlayer]] = [:]
            for s in Sound.allCases { ready[s] = SoundBox.files(of: s).compactMap { try? AVAudioPlayer(contentsOf: $0) } }
            let loop = SoundBox.file("purr").flatMap { try? AVAudioPlayer(contentsOf: $0) }
            loop?.numberOfLoops = -1
            DispatchQueue.main.async { self.clips = ready; self.purr = loop }
        }
    }

    func play(_ sound: Sound) {
        guard volume > 0, let clip = clips[sound]?.filter({ !$0.isPlaying }).randomElement() else { return }
        clip.volume = Float(volume * .random(in: 0.8...1))
        clip.currentTime = 0
        clip.play()
    }

    func purr(_ on: Bool) {
        guard on != purring, let purr else { return }
        if on {
            guard volume > 0 else { return }
            purring = true
            purr.volume = 0
            purr.play()
            purr.setVolume(Float(volume) * 0.8, fadeDuration: 0.6)
        } else {
            purring = false
            purr.setVolume(0, fadeDuration: 0.9)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.purring == false { purr.pause() } }
        }
    }

    func silence() {
        purring = false
        purr?.pause()
        clips.values.joined().forEach { $0.stop() }
    }
}
