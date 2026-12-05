import UIKit
import SwiftTerm
import Citadel
import NIOCore
import NIOSSH
import Crypto

struct HostKeyChangedError: LocalizedError {
    let hostname: String
    var errorDescription: String? {
        "The host key for \(hostname) has CHANGED. This can mean someone is intercepting the connection. If you reinstalled the server, edit the host and tap \"Forget saved host key\"."
    }
}

struct KeyParseError: LocalizedError {
    var errorDescription: String? {
        "Could not read the private key. Use an OpenSSH ed25519 or RSA key (-----BEGIN OPENSSH PRIVATE KEY-----) and check the passphrase."
    }
}

/// Trust-on-first-use host key check, like OpenSSH's known_hosts.
final class TOFUHostKeyValidator: NIOSSHClientServerAuthenticationDelegate {
    let hostname: String
    let port: Int

    init(hostname: String, port: Int) {
        self.hostname = hostname
        self.port = port
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        if let known = KnownHosts.get(hostname, port) {
            if known == presented {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(HostKeyChangedError(hostname: hostname))
            }
        } else {
            KnownHosts.set(hostname, port, presented)
            validationCompletePromise.succeed(())
        }
    }
}

/// Connects a SwiftTerm TerminalView to an interactive SSH shell.
final class SSHSession: NSObject, TerminalViewDelegate {
    let host: SavedHost
    weak var terminalView: TerminalView?
    var onTitle: ((String) -> Void)?
    var onStateChange: ((Bool) -> Void)?

    private var task: Task<Void, Never>?
    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var inputContinuation: AsyncStream<[UInt8]>.Continuation?
    private var cols = 80
    private var rows = 24
    private(set) var isConnected = false

    init(host: SavedHost) {
        self.host = host
    }

    // MARK: Connection

    func connect() {
        guard task == nil else { return }
        if let tv = terminalView {
            let term = tv.getTerminal()
            cols = term.cols
            rows = term.rows
        }
        print(to: "\u{1b}[32mConnecting to \(host.subtitle)…\u{1b}[0m\r\n")

        let (inputStream, continuation) = AsyncStream<[UInt8]>.makeStream()
        inputContinuation = continuation

        let host = self.host
        let secret = Keychain.load(for: host.id)

        task = Task { [weak self] in
            do {
                let auth = try Self.makeAuth(host: host, secret: secret)
                let client = try await SSHClient.connect(
                    host: host.hostname,
                    port: host.port,
                    authenticationMethod: auth,
                    hostKeyValidator: .custom(TOFUHostKeyValidator(hostname: host.hostname, port: host.port)),
                    reconnect: .never,
                    connectTimeout: .seconds(15)
                )
                guard let self else {
                    try? await client.close()
                    return
                }
                self.client = client

                let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true,
                    term: "xterm-256color",
                    terminalCharacterWidth: self.cols,
                    terminalRowHeight: self.rows,
                    terminalPixelWidth: 0,
                    terminalPixelHeight: 0,
                    terminalModes: SSHTerminalModes([:])
                )

                try await client.withPTY(pty) { inbound, outbound in
                    await MainActor.run {
                        self.writer = outbound
                        self.setConnected(true)
                    }
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        // Keyboard -> server, strictly in order.
                        group.addTask {
                            for await bytes in inputStream {
                                var buffer = ByteBufferAllocator().buffer(capacity: bytes.count)
                                buffer.writeBytes(bytes)
                                try await outbound.write(buffer)
                            }
                        }
                        // Server -> screen.
                        group.addTask {
                            for try await chunk in inbound {
                                let buffer: ByteBuffer
                                switch chunk {
                                case .stdout(let b): buffer = b
                                case .stderr(let b): buffer = b
                                }
                                let bytes = Array(buffer.readableBytesView)
                                await MainActor.run {
                                    self.terminalView?.feed(byteArray: bytes[...])
                                }
                            }
                        }
                        // When the shell output ends, stop everything.
                        _ = try await group.next()
                        group.cancelAll()
                    }
                }
                try? await client.close()
                await MainActor.run { self.finished(error: nil) }
            } catch is CancellationError {
                await MainActor.run { self?.finished(error: nil) }
            } catch {
                await MainActor.run { self?.finished(error: error) }
            }
        }
    }

    func disconnect() {
        inputContinuation?.finish()
        let client = self.client
        task?.cancel()
        Task { try? await client?.close() }
    }

    func reconnect() {
        disconnect()
        task = nil
        client = nil
        writer = nil
        print(to: "\r\n")
        connect()
    }

    private func setConnected(_ value: Bool) {
        isConnected = value
        onStateChange?(value)
    }

    private func finished(error: Error?) {
        setConnected(false)
        inputContinuation?.finish()
        inputContinuation = nil
        writer = nil
        client = nil
        task = nil
        let raw = error.map { String(describing: $0) } ?? ""
        if let error, !raw.lowercased().contains("alreadyclosed"), !raw.lowercased().contains("already closed") {
            let message: String
            if raw.contains("allAuthenticationOptionsFailed") {
                message = "Login failed: wrong username, password or key. Edit the host to fix it."
            } else if let localized = (error as? LocalizedError)?.errorDescription {
                message = localized
            } else if raw.lowercased().contains("connectionrefused") || raw.lowercased().contains("connection refused") {
                message = "Connection refused: is the server on and SSH running on this port?"
            } else if raw.lowercased().contains("timeout") || raw.lowercased().contains("timedout") {
                message = "Connection timed out: check the IP and your internet."
            } else {
                message = raw
            }
            print(to: "\r\n\u{1b}[31m✖ \(message)\u{1b}[0m\r\n")
        } else {
            print(to: "\r\n\u{1b}[33m[Connection closed]\u{1b}[0m\r\n")
        }
        print(to: "\u{1b}[90mTap ↻ to reconnect.\u{1b}[0m\r\n")
    }

    private func print(to text: String) {
        terminalView?.feed(text: text)
    }

    static func makeAuth(host: SavedHost, secret: HostSecret) throws -> SSHAuthenticationMethod {
        switch host.auth {
        case .password:
            return .passwordBased(username: host.username, password: secret.password)
        case .key:
            let key = secret.privateKey.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
            let passphrase = secret.passphrase.isEmpty ? nil : Data(secret.passphrase.utf8)
            if let ed = try? Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: passphrase) {
                return .ed25519(username: host.username, privateKey: ed)
            }
            if let rsa = try? Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: passphrase) {
                return .rsa(username: host.username, privateKey: rsa)
            }
            throw KeyParseError()
        }
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        inputContinuation?.yield(Array(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        cols = newCols
        rows = newRows
        guard let writer else { return }
        Task {
            try? await writer.changeSize(cols: newCols, rows: newRows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        onTitle?(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func scrolled(source: TerminalView, position: Double) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link) {
            UIApplication.shared.open(url)
        }
    }

    func bell(source: TerminalView) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
    }

    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
