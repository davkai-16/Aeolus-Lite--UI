import SwiftUI
import SceneKit

// MARK: - 3D 车辆模型控制器（相机轨道 / 自动旋转 / 角度吸附 / 缩放，逻辑未改动）

@MainActor
final class Car3DController: ObservableObject {

    var yawNode: SCNNode?
    var pitchNode: SCNNode?
    var cameraNode: SCNNode?

    /// 闲置时缓慢自动旋转（展示感）
    var autoRotateEnabled = true

    private var autoResumeTimer: Timer?
    private var zoomBase: Float?
    private var zooming = false

    func attach(yaw: SCNNode, pitch: SCNNode, camera: SCNNode) {
        self.yawNode = yaw
        self.pitchNode = pitch
        self.cameraNode = camera
        pitch.eulerAngles.x = -0.30   // 初始轻微俯视（用非可选参数，避免可选解包）
        startAutoRotate()
    }

    // MARK: 手势

    /// 拖拽旋转（增量传入）
    func orbit(dx: CGFloat, dy: CGFloat) {
        stopAutoRotate()
        autoResumeTimer?.invalidate()
        guard let yawNode, let pitchNode else { return }
        yawNode.eulerAngles.y += Float(dx) * 0.010
        let currentPitch = -pitchNode.eulerAngles.x
        let newPitch = min(1.45, max(0.04, currentPitch + Float(dy) * 0.008))
        pitchNode.eulerAngles.x = -newPitch
    }

    func endOrbit() {
        guard autoRotateEnabled else { return }
        autoResumeTimer?.invalidate()
        autoResumeTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.startAutoRotate() }
        }
    }

    func zoomBegin() {
        zooming = true
        zoomBase = cameraNode?.position.z
    }

    func zoom(scale: CGFloat) {
        guard zooming, let cameraNode, let base = zoomBase else { return }
        cameraNode.position.z = min(10.0, max(5.6, base / Float(scale)))
    }

    func zoomEnd() {
        zooming = false
    }

    // MARK: 视角

    /// 吸附到固定视角（yaw 传 nil 表示保持当前水平角度，如"俯视"）
    func snap(yaw: Float?, pitch: Float) {
        stopAutoRotate()
        autoResumeTimer?.invalidate()
        guard let yawNode, let pitchNode else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.55
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        if let yaw {
            yawNode.eulerAngles.y = nearestAngle(from: yawNode.eulerAngles.y, to: yaw)
        }
        pitchNode.eulerAngles.x = -pitch
        SCNTransaction.commit()
        endOrbit()
    }

    func startAutoRotate() {
        guard autoRotateEnabled, let yawNode else { return }
        autoResumeTimer?.invalidate()
        yawNode.removeAction(forKey: "spin")
        let spin = SCNAction.rotateBy(x: 0, y: -CGFloat.pi * 2, z: 0, duration: 48)
        spin.timingMode = .linear
        yawNode.runAction(SCNAction.repeatForever(spin), forKey: "spin")
    }

    func stopAutoRotate() {
        yawNode?.removeAction(forKey: "spin")
    }

    /// 取最短旋转路径，避免 350°→10° 这种绕远路
    private func nearestAngle(from: Float, to: Float) -> Float {
        var t = to
        while t - from > .pi { t -= 2 * .pi }
        while from - t > .pi { t += 2 * .pi }
        return t
    }
}

// MARK: - 3D 车辆视图（SceneKit，手势由 SwiftUI 层接管，逻辑未改动）

struct Car3DView: UIViewRepresentable {
    @ObservedObject var controller: Car3DController

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let (scene, yaw, pitch, camera) = CarSceneFactory.makeScene()
        view.scene = scene
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.isUserInteractionEnabled = false
        controller.attach(yaw: yaw, pitch: pitch, camera: camera)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}

// MARK: - 场景与高精度车模构建

enum CarSceneFactory {

    /// 奕炫蓝（参考奕炫 2020 款「极光蓝」车漆调校）
    private enum Paint {
        static let body      = UIColor(red: 0.10, green: 0.34, blue: 0.66, alpha: 1)
        static let glass     = UIColor(red: 0.035, green: 0.055, blue: 0.085, alpha: 1)
        static let chrome    = UIColor(red: 0.84, green: 0.88, blue: 0.93, alpha: 1)
        static let darkTrim  = UIColor(red: 0.045, green: 0.05, blue: 0.06, alpha: 1)
        static let tire      = UIColor(red: 0.055, green: 0.06, blue: 0.07, alpha: 1)
        static let rim       = UIColor(red: 0.72, green: 0.77, blue: 0.83, alpha: 1)
        static let headlamp  = UIColor(red: 0.88, green: 0.95, blue: 1.00, alpha: 1)
        static let taillamp  = UIColor(red: 1.00, green: 0.12, blue: 0.10, alpha: 1)
        static let caliper   = UIColor(red: 0.78, green: 0.13, blue: 0.11, alpha: 1)
    }

    /// 构建完整场景，返回 (场景, 水平旋转节点, 俯仰节点, 相机节点)
    static func makeScene() -> (SCNScene, SCNNode, SCNNode, SCNNode) {
        let scene = SCNScene()
        scene.background.contents = UIColor.clear

        // 摄影棚环境贴图：为蓝色金属漆提供柔和条形高光与反射
        scene.lightingEnvironment.contents = makeEnvironmentMap()
        scene.lightingEnvironment.intensity = 1.3

        // 环境光
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.intensity = 380
        ambientLight.color = UIColor(red: 0.86, green: 0.91, blue: 1.0, alpha: 1)
        let ambient = SCNNode()
        ambient.light = ambientLight
        scene.rootNode.addChildNode(ambient)

        // 主光（暖白）、冷补光、轮廓光
        addDirectionalLight(to: scene, from: SCNVector3(6, 9, 7), intensity: 950, warm: true)
        addDirectionalLight(to: scene, from: SCNVector3(-7, 6, -6), intensity: 520, warm: false)
        addDirectionalLight(to: scene, from: SCNVector3(0, 5, -10), intensity: 640, warm: false)

        // 相机轨道：pivot → yaw（水平） → pitch（俯仰） → camera
        let pivot = SCNNode()
        pivot.position = SCNVector3(0, 0.72, 0)
        let yawNode = SCNNode()
        let pitchNode = SCNNode()
        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 34
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0, 7.6)
        pivot.addChildNode(yawNode)
        yawNode.addChildNode(pitchNode)
        pitchNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(pivot)

        // 地面软阴影
        let shadow = SCNNode(geometry: makeShadowPlane())
        shadow.eulerAngles.x = -.pi / 2
        shadow.position = SCNVector3(0, 0.01, 0)
        scene.rootNode.addChildNode(shadow)

        // 车模：优先加载官方 USDZ，否则使用高精度程序化车模
        scene.rootNode.addChildNode(loadCarNode())

        return (scene, yawNode, pitchNode, cameraNode)
    }

    /// 如拿到官方奕炫 USDZ/GLB 模型，命名为 yixuan_2020_blue.usdz 加入资源目录即可自动替换。
    static func loadCarNode() -> SCNNode {
        if let url = Bundle.main.url(forResource: "yixuan_2020_blue", withExtension: "usdz"),
           let modelScene = try? SCNScene(url: url, options: nil) {
            let node = modelScene.rootNode.clone()
            node.name = "yixuan-official-usdz"
            return node
        }
        return buildCarNode()
    }

    /// 程序化构建奕炫 2020 款风格蓝色三厢轿车（车头朝 +X）。
    static func buildCarNode() -> SCNNode {
        let car = SCNNode()
        car.name = "yixuan-2020-blue"

        let bodyWidth: Float = 1.62
        let cabinWidth: Float = 1.38

        // —— 车身主体：蓝色金属清漆 ——
        let bodyGeo = SCNShape(path: bodyPath(), extrusionDepth: CGFloat(bodyWidth))
        bodyGeo.chamferRadius = 0.12
        bodyGeo.materials = [carPaint()]
        let body = SCNNode(geometry: bodyGeo)
        body.position.z = -bodyWidth / 2
        body.name = "body"
        car.addChildNode(body)

        // —— 座舱外壳（车身同色，形成 A/B/C 柱与车顶）——
        let cabinGeo = SCNShape(path: greenhousePath(), extrusionDepth: CGFloat(cabinWidth))
        cabinGeo.chamferRadius = 0.05
        cabinGeo.materials = [carPaint()]
        let cabin = SCNNode(geometry: cabinGeo)
        cabin.position.z = -cabinWidth / 2
        cabin.name = "greenhouse"
        car.addChildNode(cabin)

        // —— 玻璃：前后风挡 + 四块侧窗 ——
        addWindshield(to: car, from: CGPoint(x: 1.02, y: 0.88), to: CGPoint(x: 0.46, y: 1.25), width: 1.30)
        addWindshield(to: car, from: CGPoint(x: -0.34, y: 1.29), to: CGPoint(x: -1.45, y: 0.90), width: 1.28)
        addSideGlass(to: car, halfWidth: cabinWidth / 2 + 0.006)

        // —— 前脸：参数化点阵格栅 + 贯穿镀铬条 + 下进气口 ——
        addFrontFascia(to: car)

        // —— LED 大灯组 ——
        addHeadlights(to: car)

        // —— 贯穿式尾灯 + 鸭尾扰流 ——
        addTailLights(to: car)

        // —— 轮毂 ×4（双五辐 + 红色卡钳）——
        for x: Float in [-1.42, 1.42] {
            for z: Float in [-0.84, 0.84] {
                let wheel = makeWheel()
                wheel.position = SCNVector3(x, 0.33, z)
                car.addChildNode(wheel)
            }
        }

        // —— 后视镜、门把手、鲨鱼鳍、窗框镀铬、车牌 ——
        addMirrors(to: car, halfWidth: bodyWidth / 2)
        addDoorHandles(to: car, halfWidth: bodyWidth / 2)
        addSharkFin(to: car)
        addChromeTrim(to: car, halfWidth: cabinWidth / 2)
        addPlates(to: car)

        return car
    }

    // MARK: 车身轮廓（单位：米，车头朝 +X）

    private static func bodyPath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 2.34, y: 0.20))                                      // 前保下缘
        p.addQuadCurve(to: CGPoint(x: 2.40, y: 0.54), controlPoint: CGPoint(x: 2.46, y: 0.30))
        p.addQuadCurve(to: CGPoint(x: 2.02, y: 0.74), controlPoint: CGPoint(x: 2.26, y: 0.66))  // 机盖前沿
        p.addQuadCurve(to: CGPoint(x: 1.06, y: 0.88), controlPoint: CGPoint(x: 1.46, y: 0.83))  // 机盖
        p.addQuadCurve(to: CGPoint(x: -0.28, y: 0.94), controlPoint: CGPoint(x: 0.34, y: 0.92)) // 腰线
        p.addQuadCurve(to: CGPoint(x: -1.78, y: 0.86), controlPoint: CGPoint(x: -1.10, y: 0.92)) // 溜背
        p.addQuadCurve(to: CGPoint(x: -2.32, y: 0.66), controlPoint: CGPoint(x: -2.16, y: 0.80)) // 尾箱盖
        p.addQuadCurve(to: CGPoint(x: -2.38, y: 0.44), controlPoint: CGPoint(x: -2.42, y: 0.56)) // 尾部
        p.addQuadCurve(to: CGPoint(x: -2.32, y: 0.20), controlPoint: CGPoint(x: -2.38, y: 0.30)) // 后保下缘
        p.close()
        return p
    }

    private static func greenhousePath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 1.02, y: 0.88))
        p.addQuadCurve(to: CGPoint(x: 0.46, y: 1.25), controlPoint: CGPoint(x: 0.78, y: 1.20))  // A柱
        p.addQuadCurve(to: CGPoint(x: -0.34, y: 1.29), controlPoint: CGPoint(x: 0.02, y: 1.32)) // 顶盖
        p.addQuadCurve(to: CGPoint(x: -1.45, y: 0.90), controlPoint: CGPoint(x: -1.05, y: 1.22)) // 溜背C柱
        p.addLine(to: CGPoint(x: -1.32, y: 0.87))
        p.addLine(to: CGPoint(x: 0.92, y: 0.87))
        p.close()
        return p
    }

    // MARK: 玻璃

    private static func addWindshield(to car: SCNNode, from p1: CGPoint, to p2: CGPoint, width: Float) {
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        let span = CGFloat(sqrt(dx * dx + dy * dy))
        let geo = SCNBox(width: span, height: 0.022, length: CGFloat(width), chamferRadius: 0.008)
        geo.materials = [glassMaterial()]
        let node = SCNNode(geometry: geo)
        node.position = SCNVector3(Float((p1.x + p2.x) / 2), Float((p1.y + p2.y) / 2), 0)
        node.eulerAngles.z = Float(atan2(dy, dx))
        node.name = "windshield"
        car.addChildNode(node)
    }

    private static func addSideGlass(to car: SCNNode, halfWidth: Float) {
        let paths = [frontSideWindowPath(), rearSideWindowPath()]
        for z: Float in [-halfWidth, halfWidth] {
            for path in paths {
                let geo = SCNShape(path: path, extrusionDepth: 0.008)
                geo.chamferRadius = 0.002
                geo.materials = [glassMaterial()]
                let node = SCNNode(geometry: geo)
                node.position = SCNVector3(0, 0, z - 0.004)
                car.addChildNode(node)
            }
        }
    }

    private static func frontSideWindowPath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 0.90, y: 0.90))
        p.addLine(to: CGPoint(x: 0.48, y: 1.22))
        p.addLine(to: CGPoint(x: -0.22, y: 1.24))
        p.addLine(to: CGPoint(x: -0.22, y: 0.90))
        p.close()
        return p
    }

    private static func rearSideWindowPath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: -0.25, y: 0.90))
        p.addLine(to: CGPoint(x: -0.25, y: 1.24))
        p.addQuadCurve(to: CGPoint(x: -1.32, y: 0.95), controlPoint: CGPoint(x: -0.86, y: 1.16))
        p.addLine(to: CGPoint(x: -1.30, y: 0.90))
        p.close()
        return p
    }

    // MARK: 前脸

    private static func addFrontFascia(to car: SCNNode) {
        // 格栅底板
        let grilleGeo = SCNBox(width: 0.05, height: 0.30, length: 1.34, chamferRadius: 0.02)
        grilleGeo.materials = [blackPlastic()]
        let grille = SCNNode(geometry: grilleGeo)
        grille.position = SCNVector3(2.40, 0.44, 0)
        car.addChildNode(grille)

        // 参数化点阵装饰（奕炫家族式格栅）
        let dotGeo = SCNBox(width: 0.02, height: 0.022, length: 0.022, chamferRadius: 0.006)
        dotGeo.materials = [chromeMaterial()]
        for row in 0..<3 {
            for col in 0..<11 {
                let dot = SCNNode(geometry: dotGeo)
                let z = Float(-0.58 + Double(col) * 0.116)
                let y = Float(0.35 + Double(row) * 0.09)
                dot.position = SCNVector3(2.43, y, z)
                car.addChildNode(dot)
            }
        }

        // 贯穿镀铬饰条
        let barGeo = SCNBox(width: 0.045, height: 0.022, length: 1.52, chamferRadius: 0.008)
        barGeo.materials = [chromeMaterial()]
        let bar = SCNNode(geometry: barGeo)
        bar.position = SCNVector3(2.42, 0.63, 0)
        car.addChildNode(bar)

        // 下进气口
        let lowerGeo = SCNBox(width: 0.04, height: 0.09, length: 0.90, chamferRadius: 0.015)
        lowerGeo.materials = [blackPlastic()]
        let lower = SCNNode(geometry: lowerGeo)
        lower.position = SCNVector3(2.38, 0.25, 0)
        car.addChildNode(lower)
    }

    private static func addHeadlights(to car: SCNNode) {
        for z: Float in [-0.55, 0.55] {
            // 灯组底座
            let baseGeo = SCNBox(width: 0.05, height: 0.13, length: 0.34, chamferRadius: 0.02)
            baseGeo.materials = [blackPlastic()]
            let base = SCNNode(geometry: baseGeo)
            base.position = SCNVector3(2.39, 0.68, z)
            car.addChildNode(base)

            // LED 日行灯带
            let ledGeo = SCNBox(width: 0.055, height: 0.026, length: 0.30, chamferRadius: 0.008)
            ledGeo.materials = [emissiveMaterial(Paint.headlamp, intensity: 2.0)]
            let led = SCNNode(geometry: ledGeo)
            led.position = SCNVector3(2.42, 0.72, z)
            car.addChildNode(led)

            // 近光透镜
            let lensGeo = SCNCylinder(radius: 0.045, height: 0.02)
            lensGeo.materials = [emissiveMaterial(UIColor.white, intensity: 1.5)]
            let lens = SCNNode(geometry: lensGeo)
            lens.eulerAngles.z = .pi / 2
            lens.position = SCNVector3(2.43, 0.65, z)
            car.addChildNode(lens)
        }
    }

    private static func addTailLights(to car: SCNNode) {
        // 贯穿式尾灯（奕炫标志性灯带）
        let barGeo = SCNBox(width: 0.04, height: 0.045, length: 1.42, chamferRadius: 0.012)
        barGeo.materials = [emissiveMaterial(Paint.taillamp, intensity: 1.9)]
        let bar = SCNNode(geometry: barGeo)
        bar.position = SCNVector3(-2.39, 0.74, 0)
        car.addChildNode(bar)

        for z: Float in [-0.62, 0.62] {
            let geo = SCNBox(width: 0.05, height: 0.10, length: 0.18, chamferRadius: 0.015)
            geo.materials = [emissiveMaterial(Paint.taillamp, intensity: 2.2)]
            let node = SCNNode(geometry: geo)
            node.position = SCNVector3(-2.39, 0.72, z)
            car.addChildNode(node)
        }

        // 鸭尾扰流
        let spoilerGeo = SCNBox(width: 0.22, height: 0.025, length: 1.16, chamferRadius: 0.01)
        spoilerGeo.materials = [carPaint()]
        let spoiler = SCNNode(geometry: spoilerGeo)
        spoiler.position = SCNVector3(-2.12, 0.88, 0)
        spoiler.eulerAngles.z = 0.12
        car.addChildNode(spoiler)
    }

    // MARK: 轮毂

    private static func makeWheel() -> SCNNode {
        let hub = SCNNode()

        // 轮胎
        let tireGeo = SCNCylinder(radius: 0.33, height: 0.23)
        let tireMat = SCNMaterial()
        tireMat.lightingModel = .physicallyBased
        tireMat.diffuse.contents = Paint.tire
        tireMat.roughness.contents = 0.95
        tireGeo.materials = [tireMat]
        let tire = SCNNode(geometry: tireGeo)
        tire.eulerAngles.x = .pi / 2   // 圆柱轴向转为车宽方向
        hub.addChildNode(tire)

        // 轮辋底盘
        let rimMat = SCNMaterial()
        rimMat.lightingModel = .physicallyBased
        rimMat.diffuse.contents = Paint.rim
        rimMat.metalness.contents = 0.95
        rimMat.roughness.contents = 0.18
        let rimGeo = SCNCylinder(radius: 0.215, height: 0.235)
        rimGeo.materials = [rimMat]
        let rim = SCNNode(geometry: rimGeo)
        rim.eulerAngles.x = .pi / 2
        hub.addChildNode(rim)

        // 双五辐轮辐
        for i in 0..<10 {
            let spokeGeo = SCNBox(width: 0.014, height: 0.175, length: 0.026, chamferRadius: 0.004)
            spokeGeo.materials = [rimMat]
            let spoke = SCNNode(geometry: spokeGeo)
            let angle = Float(i) * (2 * Float.pi / 10)
            spoke.position = SCNVector3(cos(angle) * 0.105, sin(angle) * 0.105, 0)
            spoke.eulerAngles.z = angle - .pi / 2
            hub.addChildNode(spoke)
        }

        // 中心盖
        let capMat = SCNMaterial()
        capMat.lightingModel = .physicallyBased
        capMat.diffuse.contents = UIColor(red: 0.10, green: 0.12, blue: 0.15, alpha: 1)
        capMat.metalness.contents = 0.8
        capMat.roughness.contents = 0.25
        let capGeo = SCNCylinder(radius: 0.05, height: 0.245)
        capGeo.materials = [capMat]
        let cap = SCNNode(geometry: capGeo)
        cap.eulerAngles.x = .pi / 2
        hub.addChildNode(cap)

        // 红色刹车卡钳
        let caliperMat = SCNMaterial()
        caliperMat.lightingModel = .physicallyBased
        caliperMat.diffuse.contents = Paint.caliper
        caliperMat.roughness.contents = 0.4
        let caliperGeo = SCNBox(width: 0.03, height: 0.10, length: 0.045, chamferRadius: 0.008)
        caliperGeo.materials = [caliperMat]
        let caliper = SCNNode(geometry: caliperGeo)
        caliper.position = SCNVector3(0, 0.10, 0.10)
        hub.addChildNode(caliper)

        return hub
    }

    // MARK: 细节部件

    private static func addMirrors(to car: SCNNode, halfWidth: Float) {
        for z: Float in [-1, 1] {
            let baseGeo = SCNBox(width: 0.06, height: 0.04, length: 0.08, chamferRadius: 0.015)
            baseGeo.materials = [blackPlastic()]
            let base = SCNNode(geometry: baseGeo)
            base.position = SCNVector3(0.86, 0.98, z * (halfWidth - 0.02))
            car.addChildNode(base)

            let shellGeo = SCNBox(width: 0.16, height: 0.09, length: 0.11, chamferRadius: 0.035)
            shellGeo.materials = [carPaint()]
            let shell = SCNNode(geometry: shellGeo)
            shell.position = SCNVector3(0.90, 1.02, z * (halfWidth + 0.07))
            car.addChildNode(shell)
        }
    }

    private static func addDoorHandles(to car: SCNNode, halfWidth: Float) {
        for x: Float in [-0.42, 0.48] {
            for z: Float in [-1, 1] {
                let geo = SCNBox(width: 0.13, height: 0.022, length: 0.035, chamferRadius: 0.010)
                geo.materials = [chromeMaterial()]
                let node = SCNNode(geometry: geo)
                node.position = SCNVector3(x, 0.87, z * (halfWidth + 0.005))
                car.addChildNode(node)
            }
        }
    }

    private static func addSharkFin(to car: SCNNode) {
        let geo = SCNBox(width: 0.16, height: 0.055, length: 0.045, chamferRadius: 0.02)
        geo.materials = [carPaint()]
        let node = SCNNode(geometry: geo)
        node.position = SCNVector3(-0.62, 1.31, 0)
        node.eulerAngles.z = 0.15
        car.addChildNode(node)
    }

    private static func addChromeTrim(to car: SCNNode, halfWidth: Float) {
        for z: Float in [-1, 1] {
            let geo = SCNBox(width: 2.28, height: 0.014, length: 0.018, chamferRadius: 0.005)
            geo.materials = [chromeMaterial()]
            let node = SCNNode(geometry: geo)
            node.position = SCNVector3(-0.20, 0.89, z * (halfWidth - 0.02))
            car.addChildNode(node)
        }
    }

    private static func addPlates(to car: SCNNode) {
        let plateMat = SCNMaterial()
        plateMat.lightingModel = .physicallyBased
        plateMat.diffuse.contents = UIColor(red: 0.08, green: 0.24, blue: 0.62, alpha: 1)
        plateMat.roughness.contents = 0.5

        let geo = SCNBox(width: 0.02, height: 0.11, length: 0.42, chamferRadius: 0.006)
        geo.materials = [plateMat]
        let front = SCNNode(geometry: geo)
        front.position = SCNVector3(2.44, 0.30, 0)
        car.addChildNode(front)

        let rear = SCNNode(geometry: geo)
        rear.position = SCNVector3(-2.44, 0.40, 0)
        car.addChildNode(rear)
    }

    // MARK: 材质

    /// 蓝色金属漆：高金属度 + 低粗糙度，配合摄影棚环境贴图形成真实高光与反射
    private static func carPaint() -> SCNMaterial {
        let mat = SCNMaterial()
        mat.name = "Aeolus Pearl Blue"
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = Paint.body
        mat.metalness.contents = 0.78
        mat.roughness.contents = 0.20
        return mat
    }

    private static func glassMaterial() -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = Paint.glass
        mat.metalness.contents = 0.35
        mat.roughness.contents = 0.08
        return mat
    }

    private static func chromeMaterial() -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = Paint.chrome
        mat.metalness.contents = 1.0
        mat.roughness.contents = 0.08
        return mat
    }

    private static func blackPlastic() -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = Paint.darkTrim
        mat.metalness.contents = 0.15
        mat.roughness.contents = 0.72
        return mat
    }

    private static func emissiveMaterial(_ color: UIColor, intensity: CGFloat) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = color
        mat.emission.contents = color
        mat.emission.intensity = intensity
        return mat
    }

    // MARK: 环境 / 灯光 / 阴影

    /// 程序化摄影棚环境贴图（等距柱状投影）：天空渐变 + 柔光箱，供车漆反射
    private static func makeEnvironmentMap() -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let colors = [
                UIColor(red: 0.86, green: 0.92, blue: 1.00, alpha: 1).cgColor,
                UIColor(red: 0.46, green: 0.55, blue: 0.68, alpha: 1).cgColor,
                UIColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1).cgColor
            ] as CFArray
            let space = CGColorSpaceCreateDeviceRGB()
            let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.48, 1])!
            ctx.cgContext.drawLinearGradient(gradient,
                                             start: CGPoint(x: 0, y: 0),
                                             end: CGPoint(x: 0, y: size.height),
                                             options: [])

            // 柔光箱：在蓝色车漆上形成条状高光
            ctx.cgContext.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            ctx.cgContext.fill(CGRect(x: 90, y: 70, width: 260, height: 80))
            ctx.cgContext.setFillColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            ctx.cgContext.fill(CGRect(x: 620, y: 100, width: 220, height: 60))
        }
    }

    private static func addDirectionalLight(to scene: SCNScene,
                                            from position: SCNVector3,
                                            intensity: CGFloat, warm: Bool) {
        let light = SCNLight()
        light.type = .directional
        light.intensity = intensity
        light.color = warm
            ? UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
            : UIColor(red: 0.88, green: 0.93, blue: 1.0, alpha: 1)
        let node = SCNNode()
        node.light = light
        node.position = position
        node.look(at: SCNVector3(0, 0.7, 0))
        scene.rootNode.addChildNode(node)
    }

    private static func makeShadowPlane() -> SCNGeometry {
        let plane = SCNPlane(width: 5.8, height: 2.8)
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = shadowTexture()
        mat.writesToDepthBuffer = false
        plane.materials = [mat]
        return plane
    }

    private static func shadowTexture() -> UIImage {
        let size = CGSize(width: 560, height: 280)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [UIColor(white: 0, alpha: 0.80).cgColor,
                          UIColor(white: 0, alpha: 0.35).cgColor,
                          UIColor(white: 0, alpha: 0).cgColor] as CFArray
            let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1])!
            ctx.cgContext.drawRadialGradient(grad,
                                             startCenter: CGPoint(x: 280, y: 140),
                                             startRadius: 8,
                                             endCenter: CGPoint(x: 280, y: 140),
                                             endRadius: 265,
                                             options: [.drawsAfterEndLocation])
        }
    }
}
