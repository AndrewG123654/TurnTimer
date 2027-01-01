import AVFoundation
import AVKit
import SwiftUI
import TurnCore

/// The floating sign. Pictures of `FloatCard` are fed to a video layer, and the phone's own Picture in Picture floats that
/// layer over other apps. It starts by itself when you leave the app during a drive.
@MainActor public final class FloatWindow: NSObject, @preconcurrency AVPictureInPictureControllerDelegate, @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    public let layer = AVSampleBufferDisplayLayer()
    private var pip: AVPictureInPictureController?, last = "", lastDrawn = -1.0
    public private(set) var problem: String?
    public var over: String?, dark = false                        // the maps app underneath, and night colors
    public var sign = SignSize.small { didSet { if sign != oldValue { last = ""; settle() } } }
    public var change: () -> Void = {}                              // the button on the floating sign was tapped
    public var away = false                                         // another app is on screen
    public var started = false                                      // it has floated since this was last cleared
    private var pinched = false                                     // the window was pinched too small for the miles to be read
    /// Turned on only during a drive.
    public var on = false { didSet { if on != oldValue { on ? start() : stop() } } }

    private func start() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { problem = "This device can't float a window."; return }
        Self.sound()
        layer.videoGravity = .resizeAspect
        let p = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self)); p.delegate = self
        #if os(iOS)
        p.requiresLinearPlayback = true
        #endif
        pip = p; settle()
    }
    /// At the top of the screen the lock screen countdown does the work, so nothing floats.
    private func settle() {
        #if os(iOS)
        pip?.canStartPictureInPictureAutomaticallyFromInline = sign != .top
        #endif
        if sign == .top { land() }
    }
    static func sound() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: .mixWithOthers); try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
    private func stop() { pip?.stopPictureInPicture(); pip = nil; pinched = false; last = ""; lastDrawn = -1; layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    /// Waits until the phone is ready to float the sign. It floats by itself the moment you leave the app. Starting it here
    /// first, then opening a maps app, worked in simulators but left people stuck on this screen on a real iPhone.
    public func ready() async -> Bool {
        func wait(_ seconds: Double, _ done: () -> Bool) async { let end = Date().addingTimeInterval(seconds); while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(100)) } }
        guard on, pip != nil else { return false }
        await wait(3) { pip?.isPictureInPicturePossible ?? true }
        pip?.invalidatePlaybackState()                           // or it can open showing a paused video
        Testing.note("float: supported \(AVPictureInPictureController.isPictureInPictureSupported()) possible \(pip?.isPictureInPicturePossible ?? false) \(problem ?? "")")
        return pip?.isPictureInPicturePossible ?? false
    }
    /// Back in the app, the big sign is right there, so the small one would only cover it.
    public func land() { if floating { pip?.stopPictureInPicture() } }
    public var floating: Bool { pip?.isPictureInPictureActive ?? false }

    /// Draws the sign when it has changed, and at least every few seconds so the window never goes blank.
    public func show(_ t: TurnInfo, now: Double) {
        guard on, sign != .top else { return }
        let words = [t.instruction, Words.spoken(t, place: ""), "\(TurnScreen<EmptyView>.signals(t))\(t.guessed)\(t.fresh)\(dark)\(sign)\(pinched)\(over ?? "")"].joined(separator: "|")
        let r = layer.sampleBufferRenderer, dropped = r.status == .failed || r.requiresFlushToResumeDecoding      // the phone can drop the picture when the app leaves the screen or locks
        guard dropped || words != last || now - lastDrawn > 5, let frame = Self.picture(t, over: over, dark: dark, size: FloatCard.quiet(t) ? SignSize.small.shape : sign.shape, brief: sign != .big || pinched) else { return }        // drawing is the costly part
        last = words; lastDrawn = now
        if dropped { r.flush() }
        if let b = Self.sample(frame) { r.enqueue(b) }
        Testing.note("float picture: status \(r.status.rawValue) \(r.error?.localizedDescription ?? "") frame \(layer.frame) floating \(floating)")
    }

    static func picture(_ t: TurnInfo, over: String?, dark: Bool, size: CGSize = FloatCard.size, brief: Bool = false) -> CVPixelBuffer? {
        let scale = 3.0, w = Int(size.width * scale), h = Int(size.height * scale)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &made)
        guard let b = made else { return nil }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let row = CVPixelBufferGetBytesPerRow(b)
        guard let base = CVPixelBufferGetBaseAddress(b), let g = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.scaleBy(x: scale, y: scale)
        ImageRenderer(content: FloatCard(t: t, over: over, brief: brief, size: size).environment(\.colorScheme, dark ? .dark : .light)).render(rasterizationScale: scale) { _, draw in draw(g) }
        return b
    }
    static func sample(_ b: CVPixelBuffer) -> CMSampleBuffer? {
        var f: CMVideoFormatDescription?, out: CMSampleBuffer?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: b, formatDescriptionOut: &f) == noErr, let f else { return nil }
        var time = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: b, formatDescription: f, sampleTiming: &time, sampleBufferOut: &out) == noErr, let out else { return nil }
        if let a = CMSampleBufferGetSampleAttachmentsArray(out, createIfNecessary: true) as? [NSMutableDictionary], let first = a.first { first[kCMSampleAttachmentKey_DisplayImmediately] = true }
        return out
    }

    // What the phone asks a "video" about itself: endless, always playing.
    public func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) { if !playing { Task { try? await Task.sleep(for: .milliseconds(400)); if floating, away { change() } } }; c.invalidatePlaybackState() }        // our sign never pauses, so its pause button switches the size
    public func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
    public func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    public func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) { last = ""; problem = nil; started = true }        // a fresh picture right away
    public func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {
        #if os(iOS)
        let small = Double(size.width) / max(1, UITraitCollection.current.displayScale) < 170
        Testing.note("float size \(size.width)x\(size.height)"); if small != pinched { pinched = small; last = "" }
        #endif
    }
    public func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval i: CMTime, completion: @escaping () -> Void) { completion() }
    public func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) { problem = "The floating sign couldn't start: \(error.localizedDescription)" }
    public func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) { done(true) }
}

/// The video layer on screen, behind the big sign. The phone only floats a layer that's really in the app's window.
#if os(iOS)
struct FloatSource: UIViewRepresentable {
    let window: FloatWindow
    final class Holder: UIView { override func layoutSubviews() { super.layoutSubviews(); layer.sublayers?.first?.frame = bounds } }
    func makeUIView(context: Context) -> Holder { let v = Holder(); v.layer.addSublayer(window.layer); return v }
    func updateUIView(_ v: Holder, context: Context) {}
}
#else
struct FloatSource: NSViewRepresentable {
    let window: FloatWindow
    final class Holder: NSView { override func layout() { super.layout(); layer?.sublayers?.first?.frame = bounds } }
    func makeNSView(context: Context) -> Holder { let v = Holder(); v.wantsLayer = true; v.layer?.addSublayer(window.layer); return v }
    func updateNSView(_ v: Holder, context: Context) {}
}
#endif
