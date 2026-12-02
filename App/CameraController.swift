@preconcurrency import AVFoundation
import CoreVideo
import Metal
import VelariumCore

/// Runs the camera and hands its newest frame to Metal. The film is applied by FilmPreviewRenderer.
final class CameraController: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "velarium.camera")
    private let output = AVCaptureVideoDataOutput()
    private var textureCache: CVMetalTextureCache?
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var minInterval: Double = 0
    private var lastAccepted: Double = -.infinity
    private var acceptedFrames = 0
    private(set) var position: AVCaptureDevice.Position = .back
    private(set) var isAuthorized = false

    init(gpu: GPU?) {
        super.init()
        if let device = gpu?.device {
            CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        }
    }

    /// Photo Booth mirrors the picture like a mirror; the iPhone mirrors only the front camera.
    var isMirrored: Bool {
        #if os(macOS)
        return true
        #else
        return position == .front
        #endif
    }

    func start() async -> Bool {
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
        default: granted = false
        }
        isAuthorized = granted
        guard granted else { return false }
        queue.async { [self] in
            configure(position: position)
            if !session.isRunning { session.startRunning() }
        }
        return true
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func switchCamera() {
        queue.async { [self] in
            position = position == .back ? .front : .back
            configure(position: position)
        }
    }

    private func configure(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }

        for input in session.inputs { session.removeInput(input) }
        #if os(macOS)
        let device = AVCaptureDevice.default(for: .video)
        #else
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(for: .video)
        #endif
        guard let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)

        if !session.outputs.contains(output) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
        }
        #if os(iOS)
        // Deliver frames upright for a phone held in portrait.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        #endif
    }

    /// Caps how often a new camera frame is let through; 0 means every frame. Below the camera's own
    /// rate the preview, the live effects and the shutter all see the same held frame.
    func setFrameRate(_ fps: Double) {
        lock.lock(); defer { lock.unlock() }
        minInterval = fps > 0 ? 1 / fps : 0
    }

    /// Goes up by one each time a new frame is let through, so viewers can skip redrawing a held one.
    var frameNumber: Int {
        lock.lock(); defer { lock.unlock() }
        return acceptedFrames
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        lock.lock(); defer { lock.unlock() }
        // 5% slack so 15 fps from a 30 fps camera keeps every 2nd frame despite timestamp jitter.
        guard time - lastAccepted >= minInterval * 0.95 else { return }
        lastAccepted = time
        latest = buffer
        acceptedFrames += 1
    }

    private func latestBuffer() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return latest
    }

    /// The newest frame as a BGRA Metal texture. Keep the returned CVMetalTexture alive until the GPU is done.
    func currentTexture() -> (MTLTexture, CVMetalTexture)? {
        guard let cache = textureCache, let buffer = latestBuffer() else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        var cvTexture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm, width, height, 0, &cvTexture)
        guard let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) else { return nil }
        return (texture, cvTexture)
    }

    /// The newest frame as an untouched RGB image (the original that goes to Volumen).
    /// `maxSide` keeps every k-th pixel so the longer side is at most that (live effects).
    func captureImage(maxSide: Int? = nil) -> PDIImage? {
        guard let buffer = latestBuffer() else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let fullWidth = CVPixelBufferGetWidth(buffer)
        let fullHeight = CVPixelBufferGetHeight(buffer)
        let k = maxSide.map { max(1, (max(fullWidth, fullHeight) + $0 - 1) / $0) } ?? 1
        let width = fullWidth / k, height = fullHeight / k
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let source = base.assumingMemoryBound(to: UInt8.self)
        let mirror = isMirrored
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let row = source + y * k * rowBytes
            for x in 0..<width {
                let sx = (mirror ? width - 1 - x : x) * k
                let s = sx * 4
                let d = (y * width + x) * 4
                pixels[d] = row[s + 2]       // BGRA -> RGB
                pixels[d + 1] = row[s + 1]
                pixels[d + 2] = row[s]
            }
        }
        return PDIImage(width: width, height: height, kind: .rgb, pixels: pixels)
    }
}
