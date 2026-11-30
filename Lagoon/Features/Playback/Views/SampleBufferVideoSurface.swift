import AVFoundation
import LagoonEngine
import SwiftUI
import UIKit

/// Hosts the display layer the engine renders into. Holds the engine weakly,
/// like `PlayerEngineRef`: SwiftUI can keep this value past a handoff.
struct SampleBufferVideoSurface: UIViewRepresentable {
    weak var engine: SampleBufferPlayerEngine?
    var onDisplayLayerReady: ((AVSampleBufferDisplayLayer) -> Void)?

    init(
        engine: SampleBufferPlayerEngine,
        onDisplayLayerReady: ((AVSampleBufferDisplayLayer) -> Void)? = nil
    ) {
        self.engine = engine
        self.onDisplayLayerReady = onDisplayLayerReady
    }

    final class Coordinator {
        weak var engine: SampleBufferPlayerEngine?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SampleBufferVideoView {
        let view = SampleBufferVideoView()
        view.apply(context.environment.playerPictureScale, animated: false)
        guard let engine else { return view }
        engine.attach(displayLayer: view.displayLayer)
        context.coordinator.engine = engine
        onDisplayLayerReady?(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: SampleBufferVideoView, context: Context) {
        uiView.apply(
            context.environment.playerPictureScale,
            animated: !context.environment.accessibilityReduceMotion
        )
        guard let engine, context.coordinator.engine !== engine else { return }
        // The controller detaches the old renderers before publishing the
        // successor, so the layer never has two synchronizers.
        engine.attach(displayLayer: uiView.displayLayer)
        context.coordinator.engine = engine
        onDisplayLayerReady?(uiView.displayLayer)
    }
}

final class SampleBufferVideoView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// A backing layer animates nothing by itself, so the zoom is a view
    /// animation.
    func apply(_ scale: PlayerPictureScale, animated: Bool) {
        let gravity = scale.videoGravity
        guard displayLayer.videoGravity != gravity else { return }
        guard animated else {
            displayLayer.videoGravity = gravity
            return
        }
        UIView.animate(withDuration: Motion.fast) { [displayLayer] in
            displayLayer.videoGravity = gravity
        }
    }
}

extension EnvironmentValues {
    /// What the touch player asks of the picture. The surface reads it, so
    /// the hosts that build one need not pass it along.
    @Entry var playerPictureScale: PlayerPictureScale = .fit
}
