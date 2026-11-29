import AppKit
import Metal
import SceneKit

/// A simple 3D head built from shapes (head, eyes, nose, ears, mouth) that leans and
/// turns like the user's reflection. Angles are signed degrees in the user's own
/// terms: positive tilt = towards the right shoulder, positive turn = nose to the right.
final class HeadScene {
    let scene = SCNScene()
    private let pivot = SCNNode()
    private var skin: [SCNMaterial] = []
    private let camera = SCNNode()

    init(ghost: Bool, body: Bool) {
        scene.background.contents = NSColor.clear

        // Rotate around the neck, not the middle of the head, like a real head.
        pivot.position = SCNVector3(0, -0.95, 0)
        let head = Self.makeHead(skin: &skin)
        head.position = SCNVector3(0, 0.95, 0)
        pivot.addChildNode(head)
        scene.rootNode.addChildNode(pivot)

        if ghost {
            // A faint head that never moves: what straight looks like.
            var ghostSkin: [SCNMaterial] = []
            let g = Self.makeHead(skin: &ghostSkin, simple: true)
            for m in ghostSkin {
                m.diffuse.contents = NSColor.systemGreen
                m.transparency = 0.35
                m.writesToDepthBuffer = false
                m.readsFromDepthBuffer = false
                m.lightingModel = .constant
            }
            // Slightly bigger and drawn first, so the real head covers it and the green
            // shows only as a rim where the head has moved away from straight.
            g.scale = SCNVector3(1.04, 1.04, 1.04)
            g.position = SCNVector3(0, 0, -0.2)
            g.enumerateHierarchy { node, _ in node.renderingOrder = -10 }
            scene.rootNode.addChildNode(g)
        }

        if body {
            let shoulders = SCNNode(geometry: SCNCapsule(capRadius: 0.42, height: 2.9))
            shoulders.eulerAngles.z = .pi / 2
            shoulders.position = SCNVector3(0, -1.75, -0.3)
            let neck = SCNNode(geometry: SCNCylinder(radius: 0.3, height: 0.7))
            neck.position = SCNVector3(0, -1.2, -0.15)
            let cloth = SCNMaterial()
            cloth.diffuse.contents = NSColor(white: 0.45, alpha: 1)
            shoulders.geometry?.materials = [cloth]
            let neckSkin = Self.skinMaterial()
            neck.geometry?.materials = [neckSkin]
            skin.append(neckSkin)
            scene.rootNode.addChildNode(shoulders)
            scene.rootNode.addChildNode(neck)
        }

        let cam = SCNCamera()
        cam.fieldOfView = body ? 34 : 26
        camera.camera = cam
        camera.position = body ? SCNVector3(0, -0.35, 8.5) : SCNVector3(0, 0, 6.6)
        scene.rootNode.addChildNode(camera)

        let key = SCNNode()
        key.light = SCNLight()
        key.light!.type = .omni
        key.light!.intensity = 900
        key.position = SCNVector3(-3, 4, 6)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light!.type = .ambient
        fill.light!.intensity = 420
        scene.rootNode.addChildNode(fill)
    }

    var pointOfView: SCNNode { camera }

    func set(tilt: Double, turn: Double, color: NSColor) {
        // Mirror view: leaning right moves the top of the head to the screen's right
        // (negative z rotation); turning right moves the nose to the screen's right.
        let r = Double.pi / 180
        pivot.eulerAngles = SCNVector3(0, CGFloat(turn * r), CGFloat(-tilt * r))
        for m in skin { m.diffuse.contents = color }
    }

    private static func skinMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = NSColor(white: 0.8, alpha: 1)
        m.specular.contents = NSColor(white: 0.25, alpha: 1)
        m.shininess = 0.3
        return m
    }

    private static func plain(_ color: NSColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = color
        return m
    }

    private static func makeHead(skin: inout [SCNMaterial], simple: Bool = false) -> SCNNode {
        let root = SCNNode()
        let skull = SCNNode(geometry: SCNSphere(radius: 1))
        skull.scale = SCNVector3(0.84, 1.05, 0.9)
        let s = skinMaterial()
        skull.geometry?.materials = [s]
        skin.append(s)
        root.addChildNode(skull)

        let nose = SCNNode(geometry: SCNCone(topRadius: 0.04, bottomRadius: 0.17, height: 0.5))
        nose.eulerAngles.x = .pi / 2 - 0.25  // tip points at the viewer, a little down
        nose.position = SCNVector3(0, -0.12, 0.95)
        nose.geometry?.materials = [s]
        root.addChildNode(nose)

        for side in [-1.0, 1.0] {
            let ear = SCNNode(geometry: SCNSphere(radius: 0.2))
            ear.scale = SCNVector3(0.45, 1, 0.75)
            ear.position = SCNVector3(CGFloat(side * 0.84), 0.02, 0)
            ear.geometry?.materials = [s]
            root.addChildNode(ear)
        }
        if simple { return root }

        for side in [-1.0, 1.0] {
            let eye = SCNNode(geometry: SCNSphere(radius: 0.14))
            eye.position = SCNVector3(CGFloat(side * 0.32), 0.15, 0.74)
            eye.geometry?.materials = [plain(.white)]
            let pupil = SCNNode(geometry: SCNSphere(radius: 0.075))
            pupil.position = SCNVector3(0, 0, 0.1)
            pupil.geometry?.materials = [plain(NSColor(white: 0.08, alpha: 1))]
            eye.addChildNode(pupil)
            root.addChildNode(eye)
        }
        let mouth = SCNNode(geometry: SCNCapsule(capRadius: 0.04, height: 0.36))
        mouth.eulerAngles.z = .pi / 2
        mouth.position = SCNVector3(0, -0.48, 0.76)
        mouth.geometry?.materials = [plain(NSColor(red: 0.55, green: 0.25, blue: 0.25, alpha: 1))]
        root.addChildNode(mouth)
        return root
    }
}

/// Renders the head into a small picture for the menu bar.
final class MenuBarHead {
    private let head = HeadScene(ghost: false, body: false)
    private let renderer: SCNRenderer
    private var last: (Int, Int, Bool, Bool)?
    private var cached: NSImage?
    /// Small angles are hard to see at menu-bar size, so the little head leans
    /// further than the real one. The numbers next to it stay real.
    private let exaggerate = 2.0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = head.scene
        renderer.pointOfView = head.pointOfView
        renderer.autoenablesDefaultLighting = false
    }

    func image(tilt: Double, turn: Double, warning: Bool, dark: Bool) -> NSImage {
        func clamp(_ v: Double) -> Double { max(-40, min(40, v * exaggerate)) }
        // Redraw only when something visible changed (half-degree steps).
        let key = (Int((clamp(tilt) * 2).rounded()), Int((clamp(turn) * 2).rounded()), warning, dark)
        if let cached, let last, last == key { return cached }
        let color: NSColor = warning ? .systemOrange : NSColor(white: dark ? 0.86 : 0.42, alpha: 1)
        head.set(tilt: clamp(tilt), turn: clamp(turn), color: color)
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 44, height: 44), antialiasingMode: .multisampling4X)
        image.size = NSSize(width: 22, height: 22)
        last = key
        cached = image
        return image
    }
}

/// The big live head shown at the top of the menu.
final class MenuHeadView: NSView {
    private let head = HeadScene(ghost: true, body: true)
    private let sceneView: SCNView
    private let caption = NSTextField(labelWithString: "")

    init() {
        sceneView = SCNView(frame: NSRect(x: 0, y: 26, width: 260, height: 200))
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 232))
        sceneView.scene = head.scene
        sceneView.pointOfView = head.pointOfView
        sceneView.backgroundColor = .clear
        sceneView.antialiasingMode = .multisampling4X
        sceneView.isPlaying = true
        sceneView.allowsCameraControl = false
        addSubview(sceneView)
        caption.frame = NSRect(x: 0, y: 6, width: 260, height: 16)
        caption.alignment = .center
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        caption.stringValue = "Green edge = where straight would be"
        addSubview(caption)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(tilt: Double, turn: Double, warning: Bool) {
        head.set(tilt: tilt, turn: turn,
                 color: warning ? .systemOrange : NSColor(red: 0.93, green: 0.80, blue: 0.68, alpha: 1))
    }
}
