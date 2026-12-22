//
//  CameraPreviewView.swift
//  WebcamSettings
//
//  Live video preview component using AVCaptureVideoPreviewLayer
//

import SwiftUI
import AVFoundation

public struct CameraPreviewView: NSViewRepresentable {
    public let captureDevice: AVCaptureDevice?
    public let isRunning: Bool
    /// Called with width / height once the session is running, since the session
    /// preset may switch the device to a different format than it had before.
    public var onAspectRatioChange: ((CGFloat) -> Void)?

    public init(captureDevice: AVCaptureDevice?, isRunning: Bool, onAspectRatioChange: ((CGFloat) -> Void)? = nil) {
        self.captureDevice = captureDevice
        self.isRunning = isRunning
        self.onAspectRatioChange = onAspectRatioChange
    }

    public func makeNSView(context: Context) -> CameraPreviewNSView {
        let view = CameraPreviewNSView()
        view.onAspectRatioChange = onAspectRatioChange
        view.updateSession(device: captureDevice, running: isRunning)
        return view
    }

    public func updateNSView(_ nsView: CameraPreviewNSView, context: Context) {
        nsView.onAspectRatioChange = onAspectRatioChange
        nsView.updateSession(device: captureDevice, running: isRunning)
    }
}

public final class CameraPreviewNSView: NSView {
    private final class SessionToken {
        private let lock = NSLock()
        private var _cancelled = false
        private var _session: AVCaptureSession?

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _cancelled
        }

        func attach(_ session: AVCaptureSession) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !_cancelled else { return false }
            _session = session
            return true
        }

        func cancelAndTakeSession() -> AVCaptureSession? {
            lock.lock()
            defer { lock.unlock() }
            _cancelled = true
            let s = _session
            _session = nil
            return s
        }
    }

    private let sessionQueue = DispatchQueue(label: "com.willem.CamDial.previewSession", qos: .userInitiated)
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var desiredDevice: AVCaptureDevice?
    private var desiredRunning: Bool = false
    private var activeDeviceID: String?
    private var activeToken: SessionToken?
    var onAspectRatioChange: ((CGFloat) -> Void)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    deinit {
        stopSession()
    }

    public override func layout() {
        super.layout()
        previewLayer?.frame = bounds
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reconcileSession()
    }

    public func updateSession(device: AVCaptureDevice?, running: Bool) {
        desiredDevice = device
        desiredRunning = running
        reconcileSession()
    }

    private func reconcileSession() {
        let shouldRun = desiredRunning && window != nil
        guard shouldRun, let device = desiredDevice else {
            if activeDeviceID != nil || activeToken != nil {
                stopSession()
            }
            return
        }

        if activeDeviceID == device.uniqueID, activeToken != nil {
            return
        }

        stopSession()
        startSession(with: device)
    }

    private func startSession(with device: AVCaptureDevice) {
        let token = SessionToken()
        activeToken = token
        activeDeviceID = device.uniqueID

        sessionQueue.async { [weak self] in
            guard !token.isCancelled else { return }
            let session = AVCaptureSession()
            session.sessionPreset = .high

            do {
                let input = try AVCaptureDeviceInput(device: device)
                if session.canAddInput(input) {
                    session.addInput(input)
                }

                guard token.attach(session) else { return }

                DispatchQueue.main.async { [weak self] in
                    guard let self = self, !token.isCancelled else { return }
                    let layer = AVCaptureVideoPreviewLayer(session: session)
                    // Fit rather than fill: if the frame and format ever disagree, letterbox instead of cropping
                    layer.videoGravity = .resizeAspect
                    layer.frame = self.bounds
                    self.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
                    self.layer?.addSublayer(layer)
                    self.previewLayer = layer
                }

                session.startRunning()

                if token.isCancelled {
                    session.stopRunning()
                    return
                }

                let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                if dims.width > 0, dims.height > 0 {
                    let ratio = CGFloat(dims.width) / CGFloat(dims.height)
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, !token.isCancelled else { return }
                        self.onAspectRatioChange?(ratio)
                    }
                }
            } catch {
                // Device might be in exclusive use or restricted
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.activeToken === token else { return }
                    self.activeToken = nil
                    self.activeDeviceID = nil
                }
            }
        }
    }

    private func stopSession() {
        let oldToken = activeToken
        activeToken = nil
        activeDeviceID = nil

        if Thread.isMainThread {
            previewLayer?.removeFromSuperlayer()
            previewLayer = nil
        } else {
            let layer = previewLayer
            previewLayer = nil
            DispatchQueue.main.async {
                layer?.removeFromSuperlayer()
            }
        }

        if let session = oldToken?.cancelAndTakeSession() {
            sessionQueue.async {
                session.stopRunning()
            }
        }
    }
}
