import SwiftUI
import UIKit
import LocalAuthentication
import CryptoKit
import Security

// MARK: - 锁屏状态管理

/// 应用锁：首次无 PIN 强制设置；面容 ID 开关关且已有 PIN 时完全不验证；
/// 生物识别失败/取消满 3 次或系统锁定/不可用时切 PIN 模式。
final class LockManager: ObservableObject {
    static let shared = LockManager()

    @Published var isUnlocked: Bool = false
    @Published var needsPINSetup: Bool = false
    @Published var showPIN: Bool = false
    @Published var isAuthenticating: Bool = false
    @Published var errorMessage: String?
    /// PIN 页副标题（兜底原因），nil 时显示默认文案。
    @Published var pinReason: String?

    private var failureCount = 0
    private static let faceIDKey = "face_id_enabled"
    private static let pinHashAccount = "pin_hash"

    /// 面容 ID 开关，UserDefaults "face_id_enabled"，默认 true。
    var faceIDEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.faceIDKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.faceIDKey)
        }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.faceIDKey)
        }
    }

    var hasPIN: Bool { Self.readPINHash() != nil }

    /// 设备是否已录入生物识别（设置完成弹窗文案二选一用）。
    var biometryAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    /// 生物识别名称：指纹设备显示「指纹」，其余按规格写死「面容 ID」。
    var biometryName: String {
        LAContext().biometryType == .touchID ? "指纹" : "面容 ID"
    }

    private init() {
        needsPINSetup = !hasPIN
        if needsPINSetup {
            isUnlocked = false
            showPIN = true
        } else if !faceIDEnabled {
            isUnlocked = true
        } else {
            isUnlocked = false
        }
    }

    /// 切后台上锁。开关关且已有 PIN 时不锁；首次未设 PIN 时保持设置流程。
    func lock() {
        failureCount = 0
        errorMessage = nil
        if needsPINSetup {
            isUnlocked = false
            showPIN = true
            return
        }
        if !faceIDEnabled {
            isUnlocked = true
            return
        }
        isUnlocked = false
        showPIN = false
        pinReason = nil
    }

    /// 自动验证：优先生物识别，失败计数满 3 次或不可用切 PIN 模式。
    func authenticate() async {
        if needsPINSetup {
            await MainActor.run { showPIN = true }
            return
        }
        if !faceIDEnabled {
            await MainActor.run { isUnlocked = true }
            return
        }
        let already = await MainActor.run { () -> Bool in
            // PIN 模式下从后台返回不自动弹生物识别（照规格）
            if isUnlocked || isAuthenticating || showPIN { return true }
            isAuthenticating = true
            return false
        }
        if already { return }

        let context = LAContext()
        context.localizedFallbackTitle = ""
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) else {
            await MainActor.run {
                isAuthenticating = false
                showPIN = true
                pinReason = "此设备未录入面容 ID，请使用密码解锁。"
            }
            return
        }

        let result: Result<Bool, Error> = await withCheckedContinuation { continuation in
            context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "验证身份后才能查看您的证件"
            ) { success, error in
                if success {
                    continuation.resume(returning: .success(true))
                } else {
                    continuation.resume(returning: .failure(error ?? LAError(.authenticationFailed)))
                }
            }
        }

        await MainActor.run {
            isAuthenticating = false
            switch result {
            case .success:
                failureCount = 0
                errorMessage = nil
                pinReason = nil
                showPIN = false
                isUnlocked = true
            case .failure(let error):
                handleBiometricFailure(error)
            }
        }
    }

    private func handleBiometricFailure(_ error: Error) {
        let code = (error as? LAError)?.code
        switch code {
        case .some(.biometryLockout):
            failureCount = 0
            showPIN = true
            pinReason = "\(biometryName)多次验证失败已被系统锁定，请使用密码解锁。"
        case .some(.biometryNotAvailable), .some(.biometryNotEnrolled), .some(.passcodeNotSet):
            showPIN = true
            pinReason = "此设备未录入面容 ID，请使用密码解锁。"
        case .some(.authenticationFailed), .some(.userCancel), .some(.userFallback), .some(.systemCancel), .some(.appCancel):
            failureCount += 1
            if failureCount >= 3 {
                failureCount = 0
                errorMessage = nil
                showPIN = true
                pinReason = "\(biometryName) 多次验证未通过，请使用密码解锁。"
            } else if failureCount == 2 {
                errorMessage = "验证未通过，请重试（再失败一次将切换到密码解锁）"
            } else {
                errorMessage = "验证未通过，请重试"
            }
        default:
            errorMessage = "验证出现问题，请重试"
        }
    }

    /// PIN 页「改用面容 ID 验证」：切回生物识别并立即验证。
    func switchToBiometric() {
        failureCount = 0
        errorMessage = nil
        pinReason = nil
        showPIN = false
        Task { await authenticate() }
    }

    func verifyPIN(_ pin: String) -> Bool {
        guard let stored = Self.readPINHash() else { return false }
        return stored == Self.hash(pin)
    }

    func setPIN(_ pin: String) {
        Self.writePINHash(Self.hash(pin))
        needsPINSetup = false
    }

    /// PIN 校验通过后解锁（LockView 调用）。
    func unlockWithPIN() {
        failureCount = 0
        errorMessage = nil
        pinReason = nil
        showPIN = false
        isUnlocked = true
    }

    // MARK: PIN 哈希与钥匙串

    private static func hash(_ pin: String) -> String {
        let digest = SHA256.hash(data: Data("id-wallet-pin-salt:\(pin)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func readPINHash() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: pinHashAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writePINHash(_ hash: String) {
        let data = Data(hash.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: pinHashAccount,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

// MARK: - 隐私遮罩与窗口层覆盖

/// scenePhase 非 active 时的隐私遮罩：强模糊 + 蒙白，快照里看不到证件内容。
struct PrivacyMaskView: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.thickMaterial)
                .ignoresSafeArea()
            Color.white.opacity(0.85).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 40))
                Text("证件夹夹").font(.title2.bold())
            }
        }
    }
}

/// 窗口层覆盖：根 ZStack 里的锁屏/遮罩盖不住 sheet、fullScreenCover
/// （它们呈现在根视图之上），所以 inactive 时另起一个窗口盖在主窗口上，
/// 任务切换器快照和回前台未解锁期间都看不到 sheet 里的证件。
/// 窗口层级只比主窗口高一级：系统权限弹窗、面容 ID 弹窗仍在其上可操作。
/// 所有方法只在主线程调用（scenePhase / isUnlocked 变化回调）。
final class LockOverlayWindow {
    static let shared = LockOverlayWindow()

    private enum Mode: Equatable {
        case hidden
        case privacy
        case lock
    }

    private var mode: Mode = .hidden
    private var window: UIWindow?
    private var host: UIHostingController<AnyView>?

    private init() {}

    /// 主窗口上是否有 sheet / fullScreenCover / alert 呈现在根视图之上。
    var hasPresentedContent: Bool {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first,
              let mainWindow = scene.windows.first(where: { $0 !== window && $0.rootViewController != nil }),
              let root = mainWindow.rootViewController else {
            return false
        }
        var top = root
        while let presented = top.presentedViewController {
            top = presented
        }
        return top !== root
    }

    func showPrivacy() {
        setMode(.privacy, content: AnyView(PrivacyMaskView()))
    }

    /// 回前台仍锁定且有 sheet 时，窗口层换成锁屏（不透明底，盖严 sheet），
    /// 解锁后由 PrototypeApp 调 hide() 撤掉，sheet 状态原样保留。
    func showLock(_ lock: LockManager) {
        setMode(.lock, content: AnyView(LockView(lock: lock, opaqueBackdrop: true)))
    }

    func hide() {
        mode = .hidden
        window?.isHidden = true
    }

    private func setMode(_ newMode: Mode, content: AnyView) {
        guard ensureWindow() else { return }
        // 同模式不换 rootView，避免重建 LockView 丢掉已输入的 PIN。
        if mode != newMode {
            host?.rootView = content
            mode = newMode
        }
        window?.isHidden = false
        // 立即布局，确保随后的任务切换器快照拍到的是遮罩。
        host?.view.layoutIfNeeded()
    }

    private func ensureWindow() -> Bool {
        if window != nil { return true }
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else {
            return false
        }
        let host = UIHostingController(rootView: AnyView(PrivacyMaskView()))
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.rootViewController = host
        self.host = host
        self.window = window
        return true
    }
}

// MARK: - PIN 键盘（文件内私有）

private struct LockPINPad: View {
    @Binding var pin: String
    var shakeToken: Int
    var disabled: Bool
    var onComplete: (String) -> Void

    @State private var shakeOffset: CGFloat = 0

    var body: some View {
        VStack(spacing: 28) {
            HStack(spacing: 16) {
                ForEach(0..<6, id: \.self) { index in
                    Circle()
                        .fill(index < pin.count ? Color.primary : Color.secondary.opacity(0.3))
                        .frame(width: 14, height: 14)
                }
            }
            .offset(x: shakeOffset)
            .onChange(of: shakeToken) { _ in
                withAnimation(.default) { shakeOffset = 10 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                    withAnimation(.default) { shakeOffset = -10 }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    withAnimation(.default) { shakeOffset = 0 }
                }
            }

            VStack(spacing: 14) {
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "delete"]], id: \.self) { row in
                    HStack(spacing: 28) {
                        ForEach(row, id: \.self) { key in
                            keyButton(key)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func keyButton(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear.frame(width: 72, height: 72)
        } else if key == "delete" {
            Button {
                if !pin.isEmpty { pin.removeLast() }
            } label: {
                Image(systemName: "delete.left")
                    .font(.title2)
                    .frame(width: 72, height: 72)
            }
            .disabled(disabled)
        } else {
            Button {
                guard pin.count < 6 else { return }
                pin += key
                if pin.count == 6 { onComplete(pin) }
            } label: {
                Text(key)
                    .font(.system(size: 30, weight: .regular))
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(Color.secondary.opacity(0.12)))
            }
            .disabled(disabled)
        }
    }
}

// MARK: - 锁屏页

struct LockView: View {
    @ObservedObject var lock: LockManager
    /// 窗口层锁屏（盖 sheet 时）用不透明底盖严下方内容；
    /// 根覆盖层用半透明强模糊，透出首页卡堆轮廓。
    var opaqueBackdrop: Bool = false
    @Environment(\.scenePhase) private var scenePhase

    @State private var pin = ""
    @State private var firstPIN: String?
    @State private var localError: String?
    @State private var shakeToken = 0
    @State private var showSetupDone = false

    var body: some View {
        ZStack {
            if opaqueBackdrop {
                Rectangle()
                    .fill(.thickMaterial)
                    .ignoresSafeArea()
                Color.white.opacity(0.85).ignoresSafeArea()
            } else {
                // 半透明强模糊 + 蒙白：下方首页已 blur 22，只透卡堆轮廓、看不清文字。
                Rectangle()
                    .fill(.thinMaterial)
                    .ignoresSafeArea()
                Color.white.opacity(0.25).ignoresSafeArea()
            }

            VStack(spacing: 18) {
                Spacer()
                if lock.needsPINSetup {
                    setupContent
                } else if lock.showPIN {
                    pinUnlockContent
                } else {
                    biometricContent
                }
                Spacer()
                Text("密码与证件数据只保存在本机，不会上传到任何服务器。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
            }
        }
        .task {
            // 只在前台自动弹验证：切后台上锁时本视图在后台插入，
            // 后台调 LAContext 会被系统取消并误计一次失败。
            // 从后台返回由 PrototypeApp 的 scenePhase 变化重新触发。
            if scenePhase == .active, !lock.needsPINSetup, !lock.showPIN {
                await lock.authenticate()
            }
        }
        .alert("设置完成", isPresented: $showSetupDone) {
            Button("知道了") { lock.unlockWithPIN() }
        } message: {
            Text(lock.biometryAvailable
                 ? "密码已设置。已开启面容 ID 验证，以后打开应用时请先验证面容 ID；面容 ID 不可用时可用密码解锁。"
                 : "密码已设置。当前设备未录入面容 ID，将使用密码解锁；在系统设置中录入面容 ID 后，下次打开将自动使用面容 ID 验证。")
        }
    }

    // 首次设置 PIN：两次确认
    private var setupContent: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.system(size: 40))
            Text(firstPIN == nil ? "设置解锁密码" : "请再输入一次确认")
                .font(.title2.bold())
            Text("6 位数字密码，用于保护你的证件信息；面容 ID 不可用时用它解锁")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if let localError {
                Text(localError).font(.subheadline).foregroundStyle(.red)
            }
            LockPINPad(pin: $pin, shakeToken: shakeToken, disabled: false) { entered in
                if let first = firstPIN {
                    if entered == first {
                        lock.setPIN(entered)
                        pin = ""
                        firstPIN = nil
                        localError = nil
                        showSetupDone = true
                    } else {
                        localError = "两次输入不一致，请重新设置"
                        firstPIN = nil
                        pin = ""
                        shakeToken += 1
                    }
                } else {
                    firstPIN = entered
                    pin = ""
                    localError = nil
                }
            }
        }
    }

    // PIN 解锁
    private var pinUnlockContent: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.system(size: 40))
            Text("请输入解锁密码").font(.title2.bold())
            Text(lock.pinReason ?? "证件夹夹已锁定")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if let localError {
                Text(localError).font(.subheadline).foregroundStyle(.red)
            }
            LockPINPad(pin: $pin, shakeToken: shakeToken, disabled: false) { entered in
                if lock.verifyPIN(entered) {
                    pin = ""
                    localError = nil
                    lock.unlockWithPIN()
                } else {
                    localError = "密码错误，请重试"
                    pin = ""
                    shakeToken += 1
                }
            }
            if lock.biometryAvailable {
                Button("改用\(lock.biometryName)验证") {
                    pin = ""
                    localError = nil
                    lock.switchToBiometric()
                }
                .padding(.top, 4)
            }
        }
    }

    // 生物识别页
    private var biometricContent: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.system(size: 40))
            Text("证件夹夹").font(.title2.bold())
            Text("解锁后才能查看卡片内容")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if lock.isAuthenticating {
                Image(systemName: lock.biometryName == "指纹" ? "touchid" : "faceid")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                Text("正在验证身份...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let message = lock.errorMessage {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                    Task { await lock.authenticate() }
                } label: {
                    Label("再试一次", systemImage: lock.biometryName == "指纹" ? "touchid" : "faceid")
                }
                .buttonStyle(.borderedProminent)
            }
            // 无常驻「使用面容 ID 解锁」按钮（对齐 Flutter）：进入锁屏自动弹验证，
            // 只有失败后才出现上面的错误文案 +「再试一次」。
        }
    }
}

// MARK: - 修改密码

struct ChangePINView: View {
    @ObservedObject var lock: LockManager
    @Environment(\.dismiss) private var dismiss

    private enum Step { case old, new, confirm }
    @State private var step: Step = .old
    @State private var pin = ""
    @State private var firstNew: String?
    @State private var localError: String?
    @State private var shakeToken = 0

    init(lock: LockManager = .shared) {
        self.lock = lock
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 40))
            Text(title).font(.title2.bold())
            Text("6 位数字密码")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let localError {
                Text(localError).font(.subheadline).foregroundStyle(.red)
            }
            LockPINPad(pin: $pin, shakeToken: shakeToken, disabled: false) { entered in
                handle(entered)
            }
            Spacer()
        }
        .navigationTitle("修改解锁密码")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 尚未设置 PIN 时跳过旧密码步（照规格怪癖）
            if !lock.hasPIN { step = .new }
        }
    }

    private var title: String {
        switch step {
        case .old: return "请输入旧密码"
        case .new: return "设置新密码"
        case .confirm: return "请再输入一次确认"
        }
    }

    private func handle(_ entered: String) {
        switch step {
        case .old:
            if lock.verifyPIN(entered) {
                step = .new
                localError = nil
            } else {
                localError = "旧密码错误，请重试"
                shakeToken += 1
            }
            pin = ""
        case .new:
            firstNew = entered
            step = .confirm
            localError = nil
            pin = ""
        case .confirm:
            if entered == firstNew {
                lock.setPIN(entered)
                pin = ""
                dismiss()
            } else {
                localError = "两次输入不一致，请重新设置"
                firstNew = nil
                step = .new
                pin = ""
                shakeToken += 1
            }
        }
    }
}
