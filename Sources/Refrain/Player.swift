import AVFoundation
import MediaPlayer

/// AVPlayer et non AVAudioPlayer : les M4A de Suno contiennent de l'Opus, que
/// seul AVPlayer lit avec la bonne durée et le déplacement.
final class Player: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var error: String?
    @Published var volume: Float = UserDefaults.standard.object(forKey: "volume") == nil ? 1 : UserDefaults.standard.float(forKey: "volume") {
        didSet { av.volume = volume; UserDefaults.standard.set(volume, forKey: "volume") }
    }
    var onEnd: () -> Void = {}

    private let av = AVPlayer()
    private var observers: [NSObjectProtocol] = []
    private var statusWatch: NSKeyValueObservation?
    private var title = ""
    private var seeks = 0

    init() {
        av.volume = volume
        _ = av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] t in
            guard let self, self.seeks == 0, t.seconds.isFinite else { return }
            self.time = t.seconds
            if let d = self.av.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
        }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            guard let self, n.object as? AVPlayerItem === self.av.currentItem else { return }
            self.playing = false
            self.onEnd()
        })
    }

    func load(_ t: Track, at start: Double = 0, play: Bool = true) {
        error = nil
        title = t.name
        duration = t.duration ?? 0
        time = start
        let item = AVPlayerItem(url: t.audio)
        statusWatch = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let why = item.error?.localizedDescription ?? "format inconnu"
            DispatchQueue.main.async {
                guard let self, self.av.currentItem === item else { return }
                self.playing = false
                self.error = "Lecture impossible : \(why)"
            }
        }
        av.replaceCurrentItem(with: item)
        if start > 0 { seek(start) }
        if play { av.play() } else { av.pause() }
        playing = play
        publish()
    }

    func toggle() {
        guard av.currentItem != nil else { return }
        if playing { av.pause() } else {
            if duration > 0, time >= duration - 0.3 { seek(0) }
            av.play()
        }
        playing.toggle()
        publish()
    }

    func seek(_ s: Double) {
        let to = max(0, duration > 0 ? min(s, duration) : s)
        time = to
        seeks += 1
        av.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.seeks -= 1; self?.publish() }
        }
    }

    func stop() {
        av.replaceCurrentItem(with: nil)
        playing = false; time = 0; duration = 0
        publish()
    }

    /// « À l'écoute » du centre de contrôle et touches multimédia.
    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard av.currentItem != nil else { center.nowPlayingInfo = nil; center.playbackState = .stopped; return }
        center.nowPlayingInfo = [MPMediaItemPropertyTitle: title,
                                 MPMediaItemPropertyPlaybackDuration: duration,
                                 MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
                                 MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        center.playbackState = playing ? .playing : .paused
    }
}
