import Core
import CorePhone
import Foundation

// This file handles a phone that reaches this Mac directly. kelpd serves the page and answers the phone's calls on a
// localhost port (`PhoneServer`), and Tailscale, or a tunnel the user set up, brings the phone to that port.

extension PhoneBridge {
    /// How a phone reaches this Mac (`phone.via`). It goes through a relay, or straight to the page that kelpd serves
    /// itself, either over Tailscale or at an address the user gives.
    enum Way: Equatable {
        case relay(URL)
        case tailscale(port: UInt16)
        case address(String?, port: UInt16)
        /// The address a link opens at, as far as the setting tells it. A link made for another one is dead.
        var place: String {
            switch self {
            case .relay(let base): "relay \(base.absoluteString)"
            case .tailscale: "tailscale"
            case .address(let address, _): "address \(address ?? "")"
            }
        }
        var name: String {
            switch self {
            case .relay: "relay"
            case .tailscale: "tailscale"
            case .address: "address"
            }
        }
    }

    /// Retry timers and heartbeats end as soon as the transport changes.
    func waitWhileActive(_ duration: Duration) async -> Bool {
        do { try await Task.sleep(for: duration) } catch { return false }
        return !Task.isCancelled
    }

    /// Starts this Mac's own server on `port`.
    func serve(_ port: UInt16) {
        guard port != 0 else {
            failure = "Set phone.port to a whole number from 1 to 65535."
            return
        }
        guard let page = PhoneHTTP.page else {
            failure = "This Kelp has no phone page in it."
            return
        }
        do {
            let server = try PhoneServer(
                port: port, page: page,
                call: { [weak self] server, id, device, box, events in
                    await self?.called(on: server, id, device: device, box: box, events) ?? .refused(503)
                },
                left: { [weak self] id in Task { await self?.cut([id], telling: false) } })
            self.server = server
            server.start { [weak self, weak server] error in
                guard let server else { return }
                Task { await self?.serverChanged(server, port: port, error: error) }
            }
        } catch {
            serverFailed(port, error.localizedDescription)
        }
    }

    private func serverChanged(_ server: PhoneServer, port: UInt16, error: String?) {
        guard self.server === server else { return }
        if let error {
            self.server = nil
            server.stop()
            serverFailed(port, error)
        } else if case .tailscale = way {
            publishTailscale(port)
        } else {
            (connected, failure) = (true, nil)
        }
    }

    private func serverFailed(_ port: UInt16, _ error: String) {
        (connected, tailnet, pairing) = (false, nil, nil)
        failure = "Kelp can't serve the phone's page on port \(port): \(error)"
        let previous = following
        previous?.cancel()
        following = Task {
            await previous?.value
            if !Task.isCancelled { await recoverPublication() }
            if await waitWhileActive(.seconds(15)) { serve(port) }
        }
    }

    /// Handles one call that came to this Mac's own server. It refuses the call, answers it sealed, or keeps it open as
    /// an event stream.
    func called(on server: PhoneServer, _ id: String, device: String, box: String, _ events: PhoneServer.Events) async
        -> PhoneServer.Answer
    {
        guard self.server === server else { return .refused(503) }
        switch admit(Sent(id: id, device: device, box: box)) {
        case .refused(let status): return .refused(status)
        case .answer(let box): return .box(box)
        case .events(var stream):
            stream.write = events.write
            stream.end = { _ in events.end() }
            streams[id] = stream
            return .stream
        case .ask(let ask, let asking, let key):
            let reply = await answer(ask, from: asking)
            let box = Self.sealed { try PhoneSeal.seal(reply, about: "r\(Int64(ask.n))", key: key) }
            return box.map(PhoneServer.Answer.box) ?? .refused(500)
        }
    }

    /// Keeps Tailscale serving the page at this Mac's name in its tailnet, and keeps the phones' streams open
    /// meanwhile. It asks Tailscale again every minute, because Tailscale may have been signed out, or installed since,
    /// and at once when Settings asks (`check`).
    func followTailscale(_ port: UInt16) async {
        let tailscale = tailscale
        checking = []
        while !Task.isCancelled {
            let asked = checking ?? []
            checking = []
            let served: Result<String, PhoneTailscale.Failed>, phone: Bool?
            do {
                (served, phone) = try await Slots.elsewhere {
                    let served = tailscale.serve(port)
                    return (served, served.steps.signedIn ? tailscale.seesPhone() : nil)
                }
            } catch { (served, phone) = (.failure(PhoneTailscale.Failed(message: error.rpcMessage)), nil) }
            guard !Task.isCancelled else {
                asked.forEach { $0.resume() }
                break
            }
            switch served {
            case .success(let address):
                if tailnet != address { pairing = nil }
                (tailnet, failure, connected) = (address, nil, true)
            case .failure(let why): (tailnet, failure, connected, pairing) = (nil, why.message, false, nil)
            }
            tailscaleSteps = served.steps
            tailscaleSteps?.phone = phone
            asked.forEach { $0.resume() }
            for _ in 0..<4 {
                guard await pauseUnlessAsked(.seconds(15)) else { break }
                for stream in streams.values { stream.write("\n") }   // A proxy on the way cuts a silent connection.
            }
        }
        checking?.forEach { $0.resume() }
        checking = nil
        await withdrawPublication()
    }

    /// Waits `duration`; false when the wait was cut short, by the transport changing or by `check`.
    private func pauseUnlessAsked(_ duration: Duration) async -> Bool {
        guard checking?.isEmpty != false else { return false }
        let pause = Task { _ = await waitWhileActive(duration) }
        self.pause = pause
        await withTaskCancellationHandler {
            await pause.value
        } onCancel: {
            pause.cancel()
        }
        return !Task.isCancelled && !pause.isCancelled
    }

    /// Has Tailscale asked again now, for someone who just changed something there, and returns what came of it. One
    /// that comes during a check waits for the next, because that check may have looked before the change.
    func check() async -> PhoneState {
        if checking != nil {
            await withCheckedContinuation {
                checking?.append($0)
                pause?.cancel()
            }
        }
        return state()
    }

    /// On launch, even when Phone is off or its listener cannot start, retire the previous process’s background route.
    func recoverPublication() async {
        do {
            guard try !tailscale.owners().isEmpty else {
                cleanupError = nil
                return
            }
        } catch {
            retryWithdrawal(error)
            return
        }
        guard beginPublicationWork() else { return }
        defer { publications.leave() }
        await withdrawPublication(leavingLiveKelp: true)
    }

    /// `leavingLiveKelp`: the route is a previous process's, so one that another Kelp serves now (a second Kelp home on
    /// the same port) stays.
    private func withdrawPublication(leavingLiveKelp: Bool = false) async {
        cleanupRetry?.cancel()
        let tailscale = tailscale
        do {
            // A route left in a profile that isn't selected goes at the next launch or Phone change, not on a timer.
            _ = try await Slots.elsewhere { try tailscale.withdraw(leavingLiveKelp: leavingLiveKelp) }
            cleanupError = nil
        } catch { retryWithdrawal(error) }
    }

    private func retryWithdrawal(_ error: Error) {
        let why = "Couldn’t remove the phone’s Tailscale route: " + error.rpcMessage
        cleanupError = why
        Log.session.error("\(why, privacy: .public)")
        // A disconnected profile can be selected again while Phone stays off.
        guard !stopping.withLock({ $0 }) else { return }
        cleanupRetry?.cancel()
        cleanupRetry = Task {
            if await waitWhileActive(.seconds(60)) { hear(.reconcile) }
        }
    }
}
