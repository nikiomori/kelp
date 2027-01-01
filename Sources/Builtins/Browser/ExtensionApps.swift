// An extension and its app on this Mac (Bitwarden's unlocks it with Touch ID). kelpd finds and runs the app's helper;
// here are WebKit's two ways to reach it: one message with one answer, or a port that stays open.
import Core
import CorePasswords
import DesignKit
import Foundation
import KelpKit
import WebKit
import os

@available(macOS 15.4, *)
extension WebExtensions {
    /// What the call that starts a helper says. An extension is who its store says, never who it says it is, so one
    /// from a file reaches no app.
    private func opening(_ id: String, _ name: String?, for context: WKWebExtensionContext) -> NativeHostOpen {
        let store = added.first { $0.id == context.uniqueIdentifier }?.source
        let gecko = context.webExtension.manifest["browser_specific_settings"] as? [String: Any]
        let caller = store.flatMap { store in
            ExtensionStores.isChromes(store)
                ? "chrome-extension://\(store)/" : (gecko?["gecko"] as? [String: Any])?["id"] as? String
        }
        return NativeHostOpen(id: id, name: name ?? "", caller: caller ?? "")
    }

    /// What the helper `id` will say, until it ends.
    private func hearing(_ id: String) -> AsyncStream<String> {
        let (says, tell) = AsyncStream<String>.makeStream()
        helpers[id] = tell
        return says
    }
    func heard(_ said: NativeHostEvent) {
        if let message = said.message { helpers[said.id]?.yield(message) } else { hungUp(said.id) }
    }
    private func hungUp(_ id: String) { helpers.removeValue(forKey: id)?.finish() }
    /// The helpers go with the kelpd that ran them.
    func followKelpd() {
        track(owner: self) { [app] in
            app.connected
        } changed: { [weak self] connected in
            if !connected { self?.helpers.keys.forEach { self?.hungUp($0) } }
        }
    }

    private static func text(_ message: Any) -> String? {
        Logger.kelp("browser").attempt("writing an app a message") {
            String(
                decoding: try JSONSerialization.data(withJSONObject: message, options: .fragmentsAllowed), as: UTF8.self
            )
        }
    }
    private static func read(_ message: String) -> Any? {
        Logger.kelp("browser").attempt("reading an app's message") {
            try JSONSerialization.jsonObject(with: Data(message.utf8), options: .fragmentsAllowed)
        }
    }
    /// The daemon's words, where the extension looks for them.
    private static func told(_ error: any Error) -> any Error {
        CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: AppModel.message(error)])
    }

    func webExtensionController(
        _: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier name: String?,
        for context: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void
    ) {
        let id = UUID().uuidString, call = opening(id, name, for: context), text = Self.text(message) ?? "null"
        let says = hearing(id)
        Task {
            var answers = says.makeAsyncIterator()
            do {
                _ = try await app.get(call)
                _ = try await app.get(NativeHostSend(id: id, message: text))
                guard let answer = await answers.next() else {
                    throw RPCError.internalError("The app closed without an answer.")
                }
                replyHandler(Self.read(answer), nil)
            } catch { replyHandler(nil, Self.told(error)) }
            hungUp(id)
            await app.quiet(NativeHostClose(id: id))
        }
    }

    // The port is taken at once, before kelpd answers: WebKit loses what the extension says until then. One that
    // reaches no app closes with the reason, as in Chrome.
    func webExtensionController(
        _: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort, for context: WKWebExtensionContext,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        let id = UUID().uuidString, call = opening(id, port.applicationIdentifier, for: context), says = hearing(id)
        let (sent, send) = AsyncStream<String>.makeStream()
        port.messageHandler = { message, _ in
            if let text = message.flatMap(Self.text) { send.yield(text) }
        }
        port.disconnectHandler = { _ in send.finish() }
        completionHandler(nil)
        Task {
            do {
                _ = try await app.get(call)
                for await text in sent { _ = try await app.get(NativeHostSend(id: id, message: text)) }
            } catch {
                if !port.isDisconnected { port.disconnect(throwing: Self.told(error)) }
            }
            hungUp(id)
            await app.quiet(NativeHostClose(id: id))
        }
        Task {
            for await message in says {
                if let message = Self.read(message) { port.sendMessage(message) { _ in } }
            }
            send.finish()
            if !port.isDisconnected { port.disconnect() }
        }
    }
}
