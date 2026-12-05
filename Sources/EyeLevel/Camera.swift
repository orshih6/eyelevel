import AVFoundation
import Vision
import EyeLevelCore

struct FaceAngles {
    /// Lean towards a shoulder (eye line), degrees.
    var tilt: Double?
    /// Turn to the side (nose beside the eye midpoint), degrees, approximate.
    var turn: Double?
    /// Nod: Vision's face pitch in degrees, positive = head down. Shown only, never warned on.
    var pitch: Double?
}

/// Reads the built-in camera a few times a second and reports the head's angles
/// (nil fields when no usable face). Frames are analysed in memory and dropped; nothing
/// is saved or sent anywhere.
final class EyeCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Called on a background queue.
    var onAngles: ((FaceAngles) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "eyelevel.camera")
    private let analysesPerSecond: Double = 4
    private var lastAnalysis = Date.distantPast
    private var configured = false

    var isRunning: Bool { session.isRunning }

    static func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: done(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() {
        queue.async { [self] in
            if !configured { configured = configure() }
            if configured && !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() -> Bool {
        let device = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified
        ).devices.first ?? AVCaptureDevice.default(for: .video)
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return false }

        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .low
        guard session.canAddInput(input) else { session.commitConfiguration(); return false }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); return false }
        session.addOutput(output)
        session.commitConfiguration()

        // Ask the camera for fewer frames when it allows it; saves power.
        if (try? device.lockForConfiguration()) != nil {
            let lowest = device.activeFormat.videoSupportedFrameRateRanges.map(\.minFrameRate).min() ?? 30
            let fps = max(lowest, 10)
            if fps < 30 {
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
            }
            device.unlockForConfiguration()
        }
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastAnalysis) >= 1 / analysesPerSecond else { return }
        lastAnalysis = now
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onAngles?(Self.angles(in: pixels))
    }

    private static func angles(in pixels: CVPixelBuffer) -> FaceAngles {
        // Pitch comes from the face-rectangles request (revision 3); the landmarks are
        // then read for that same face.
        let rects = VNDetectFaceRectanglesRequest()
        rects.revision = VNDetectFaceRectanglesRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        guard (try? handler.perform([rects])) != nil,
              // The biggest face is the person at the laptop.
              let found = rects.results?.max(by: { area($0) < area($1) }) else { return FaceAngles() }
        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = [found]
        guard (try? handler.perform([request])) != nil,
              let face = request.results?.first,
              let landmarks = face.landmarks else { return FaceAngles() }
        let pitch = found.pitch.map { $0.doubleValue * 180 / .pi }

        let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        guard let a = center(landmarks.leftPupil, landmarks.leftEye, size),
              let b = center(landmarks.rightPupil, landmarks.rightEye, size) else { return FaceAngles(pitch: pitch) }
        let turn = center(nil, landmarks.nose, size).flatMap { noseTurnDegrees(eyeA: a, eyeB: b, nose: $0) }
        return FaceAngles(tilt: eyeLineDegrees(a, b), turn: turn, pitch: pitch)
    }

    private static func area(_ f: VNFaceObservation) -> CGFloat { f.boundingBox.width * f.boundingBox.height }

    private static func center(_ pupil: VNFaceLandmarkRegion2D?, _ eye: VNFaceLandmarkRegion2D?,
                               _ size: CGSize) -> CGPoint? {
        let region = (pupil?.pointCount ?? 0) > 0 ? pupil : eye
        guard let region, region.pointCount > 0 else { return nil }
        let points = region.pointsInImage(imageSize: size)
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }
}
