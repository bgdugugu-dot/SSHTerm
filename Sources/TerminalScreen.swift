import SwiftUI
import SwiftTerm

struct TerminalScreen: View {
    let host: SavedHost
    @StateObject private var model: TerminalModel

    init(host: SavedHost) {
        self.host = host
        _model = StateObject(wrappedValue: TerminalModel(host: host))
    }

    var body: some View {
        TerminalHostView(model: model)
            .background(Color.black)
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationTitle(model.title.isEmpty ? host.displayName : model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { model.changeFont(by: -1) } label: { Image(systemName: "textformat.size.smaller") }
                    Button { model.changeFont(by: 1) } label: { Image(systemName: "textformat.size.larger") }
                    Button { model.session.reconnect() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(model.connected)
                }
            }
            .onDisappear { model.session.disconnect() }
    }
}

final class TerminalModel: ObservableObject {
    let session: SSHSession
    @Published var title = ""
    @Published var connected = false
    @AppStorage("sshterm.fontsize") private var fontSize: Double = 13
    weak var view: TerminalView?

    init(host: SavedHost) {
        session = SSHSession(host: host)
        session.onTitle = { [weak self] title in
            DispatchQueue.main.async { self?.title = title }
        }
        session.onStateChange = { [weak self] value in
            DispatchQueue.main.async { self?.connected = value }
        }
    }

    var font: UIFont { UIFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular) }

    func changeFont(by delta: Double) {
        fontSize = min(28, max(8, fontSize + delta))
        view?.font = font
    }
}

struct TerminalHostView: UIViewRepresentable {
    @ObservedObject var model: TerminalModel

    func makeUIView(context: Context) -> TerminalView {
        let tv = TerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 600), font: model.font)
        tv.terminalDelegate = model.session
        tv.nativeBackgroundColor = .black
        tv.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        tv.optionAsMetaKey = true
        model.view = tv
        model.session.terminalView = tv
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            _ = tv.becomeFirstResponder()
            model.session.connect()
        }
        return tv
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {}
}
