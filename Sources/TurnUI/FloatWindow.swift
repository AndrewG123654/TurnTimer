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
    /// Turned on only during a drive.
    public var on = false { didSet { if on != oldValue { on ? start() : stop() } } }

    private func start() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { problem = "This device can't float a window."; return }
        Self.sound()
        layer.videoGravity = .resizeAspect
        let p = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self)); p.delegate = self
        #if os(iOS)
        p.canStartPictureInPictureAutomaticallyFromInline = true; p.requiresLinearPlayback = true
        #endif
        pip = p
    }
    static func sound() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: .mixWithOthers); try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
    private func stop() { pip?.stopPictureInPicture(); pip = nil; last = ""; lastDrawn = -1; layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    /// Floats the sign now and says whether it worked, so nobody drives off without it.
    public func float() async -> Bool {
        func wait(_ seconds: Double, _ done: () -> Bool) async { let end = Date().addingTimeInterval(seconds); while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(100)) } }
        guard on, pip != nil else { return false }
        await wait(3) { pip?.isPictureInPicturePossible ?? true }
        pip?.invalidatePlaybackState()                           // or it can open showing a paused video
        pip?.startPictureInPicture()
        await wait(2) { floating }
        Testing.note("float: supported \(AVPictureInPictureController.isPictureInPictureSupported()) floating \(floating) \(problem ?? "")")
        return floating
    }
    /// Back in the app, the big sign is right there, so the small one would only cover it.
    public func land() { if floating { pip?.stopPictureInPicture() } }
    public var floating: Bool { pip?.isPictureInPictureActive ?? false }

    /// Draws the sign when it has changed, and at least every few seconds so the window never goes blank.
    public func show(_ t: TurnInfo, now: Double) {
        guard on else { return }
        let words = [t.instruction, Words.spoken(t, place: ""), "\(TurnScreen<EmptyView>.signals(t))\(t.guessed)"].joined(separator: "|")
        let r = layer.sampleBufferRenderer, dropped = r.status == .failed || r.requiresFlushToResumeDecoding      // the phone can drop the picture when the app leaves the screen or locks
        guard dropped || words != last || now - lastDrawn > 5, let frame = Self.picture(t) else { return }        // drawing is the costly part
        last = words; lastDrawn = now
        if dropped { r.flush() }
        if let b = Self.sample(frame) { r.enqueue(b) }
        Testing.note("float picture: status \(r.status.rawValue) \(r.error?.localizedDescription ?? "") frame \(layer.frame) floating \(floating)")
    }

    static func picture(_ t: TurnInfo) -> CVPixelBuffer? {
        let scale = 3.0, w = Int(FloatCard.size.width * scale), h = Int(FloatCard.size.height * scale)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &made)
        guard let b = made else { return nil }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let row = CVPixelBufferGetBytesPerRow(b)
        guard let base = CVPixelBufferGetBaseAddress(b), let g = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.scaleBy(x: scale, y: scale)
        ImageRenderer(content: FloatCard(t: t)).render(rasterizationScale: scale) { _, draw in draw(g) }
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
    public func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {}
    public func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
    public func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    public func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) { last = ""; problem = nil }        // a fresh picture right away
    public func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}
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
