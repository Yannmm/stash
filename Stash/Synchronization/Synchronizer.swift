//
//  Synchronizer.swift
//  Stash
//
//  Created by Rayman on 2026/5/11.
//

import Foundation
import Combine
import SwiftUI

/// Keeps the local document in sync with the selected remote provider.
///
/// Local is the hub: edits are written locally first, then pushed. `reconcile(provider:remote:)` decides
/// push vs. pull by sidecar uid, then timestamp (last writer wins). It runs on readiness, on every remote
/// poll tick / change, and all sync work is serialized through `lane`. See `docs/synchronization.md`.
class Synchronizer {
    let _approach: CurrentValueSubject<Option, Never>!
    
    var approach: AnyPublisher<Option, Never> { _approach.eraseToAnyPublisher() }
    
    func setApproach(_ value: Option) {
        _approach.send(value)
    }
    
    private let _readiness = PassthroughSubject<Result<ProviderReadiness, Error>?, Never>()
    
    private let _error = CurrentValueSubject<(String, Error)?, Never>(nil)
    
    /// Current approach with its readiness and latest error, consumers render it their own way.
    var status: AnyPublisher<Status, Never> { _status.compactMap { $0 }.eraseToAnyPublisher() }
    
    private let _status = CurrentValueSubject<Status?, Never>(nil)
    
    var onChange: AnyPublisher<Void, Never> { _onChange.eraseToAnyPublisher() }
    
    private let _onChange = PassthroughSubject<Void, Never>()
    
    private var cancellables = Set<AnyCancellable>()
    
    private let providers: [Option: any Provider]
    
    private let remoteProviders: [Option: any RemoteProvider]
    
    private let local: LocalProvider
    
    private let _history: History
    
    /// Local sync history, oldest first. Emits on the sync lane, not main.
    var history: AnyPublisher<[History.Record], Never> { _history.publisher }
    
    private let lane = Lane()
    
    private var remote: (any RemoteProvider)? {
        let a = _approach.value
        return providers[a] as? (any RemoteProvider)
    }
    
    init(approach: Option, remoteProviders: [Option: any RemoteProvider], localProvider: LocalProvider, history: History = History()) {
        self._history = history
        self._approach = CurrentValueSubject<Option, Never>(approach)
        self.remoteProviders = remoteProviders
        self.providers = remoteProviders.mapValues { $0 as any Provider }
            .merging([Option.local: localProvider].mapValues { $0 as any Provider },
                     uniquingKeysWith: { _, new in new })
        self.local = localProvider
        bind()
    }
    
    private func bind() {
        self._approach
            .removeDuplicates()
            .scan((Option?.none, Option?.none)) { pair, value in
                (pair.1, value)
            }
            .compactMap { pair in
                pair.1.map { (pair.0, $0) }
            }
            .sink { [weak self]  x  in
                let old = x.0
                let new = x.1
                let oldProvider = old != nil ? self?.providers[old!] : nil
                let newProvider = self?.providers[new]
                Task {
                    do {
                        try await oldProvider?.pause()
                        try await newProvider?.prepare()
                    } catch {
                        self?._error.send(("rotate provider from \(old?.rawValue ?? "N/A") to \(new.rawValue)", error))
                    }
                }
            }
            .store(in: &cancellables)
        
        _approach
            .map { self.remoteProviders[$0] }
            .map { p in
                guard let readiness = p?.readiness else {
                    return Just<Result<any ProviderReadiness, Error>?>(nil).eraseToAnyPublisher()
                }
                return readiness
                    .map { Optional($0) }
                    .eraseToAnyPublisher()
            }
            .switchToLatest()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { x in
                self._readiness.send(x)
            }
            .store(in: &cancellables)
        
        _approach
            .map { self.remoteProviders[$0] }
            .map({ p in
                guard let error = p?.strayError else {
                    return Just<(String, Error)?>(nil).eraseToAnyPublisher()
                }
                return error
            })
            .switchToLatest()
            .sink { [weak self] x in
                guard let self else { return }
                self._error.send(x)
                // Remote sidecar reads by polling or monitoring
                if let (context, error) = x {
                    let option = self._approach.value
                    self.lane.enqueue {
                        self._history.log(kind: .fetch,
                                          trigger: .remoteChange,
                                          provider: option,
                                          outcome: .failure(context: context, message: error.localizedDescription))
                    }
                }
            }
            .store(in: &cancellables)
        
        
        _readiness
            .filter { result in
                guard let r = result else { return false }
                switch r {
                case .success(let r):
                    return r.ready
                case .failure(_):
                    return false
                }
            }
            .sink { [weak self] _ in
                guard let self, let r = self.remote else { return }
                let option = self._approach.value
                self.lane.enqueue {
                    let remoteSidecar: Sidecar?
                    do {
                        remoteSidecar = try await self._remoteSidecar(r)
                    } catch {
                        self._error.send(("compare", error))
                        self._history.log(kind: .fetch,
                                          trigger: .readiness,
                                          provider: option,
                                          outcome: .failure(context: "compare", message: error.localizedDescription))
                        return
                    }
                    await self.reconcile(option, provider: r, remote: remoteSidecar, trigger: .readiness)
                }
            }
            .store(in: &cancellables)
        
        local.onArrive
            .sink { [weak self] _ in
                self?._onChange.send(())
            }
            .store(in: &cancellables)
        
        
        _approach
            .removeDuplicates()
            .map { [weak self] option -> AnyPublisher<(Option, any RemoteProvider, Sidecar?), Never> in
                guard let p = self?.remoteProviders[option] else {
                    return Empty().eraseToAnyPublisher()
                }
                return p.onArrive.map { (option, p, $0) }.eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] option, provider, remoteSidecar in
                guard let self else { return }
                // Drop ticks while a reconcile is pending, the next tick retries
                self.lane.enqueue(droppable: true) {
                    // A healthy tick means sync has recovered, so drop the stale error
                    if await self.reconcile(option, provider: provider, remote: remoteSidecar, trigger: .remoteChange), self._error.value != nil {
                        self._error.send(nil)
                    }
                }
            }
            .store(in: &cancellables)
        
        _approach
            .removeDuplicates()
            .sink { [weak self] _ in
                self?._error.send(nil)
            }
            .store(in: &cancellables)
        
        Publishers.CombineLatest(_readiness, _error)
            .map { [unowned self] t2 in
                Status(approach: self._approach.value, readiness: t2.0, error: t2.1, retryable: self.remote != nil)
            }
            .sink { [weak self] status in
                self?._status.send(status)
            }
            .store(in: &cancellables)
        
        
    }
    
    // MARK: - Public API
    
    func save(document html: String) {
        lane.enqueue { [self] in
            let option = _approach.value
            let sidecar: Sidecar
            do {
                sidecar = try local.write(html: html)
            } catch {
                _error.send(("save", error))
                _history.log(kind: .save,
                             trigger: .save,
                             provider: .local,
                             outcome: .failure(context: "save", message: error.localizedDescription))
                return
            }
            // Local write and direct push are one entry
            guard let r = remote else {
                _history.log(kind: .save,
                             trigger: .save,
                             provider: .local,
                             outcome: .success,
                             sidecar: sidecar)
                return
            }
            do {
                guard let document = try await _localDocument() else {
                    throw SyncError.fileNotFound(FileName.document)
                }
                try await r.send(document: document, sidecar: sidecar)
                _history.log(kind: .save,
                             trigger: .save,
                             provider: option,
                             outcome: .success,
                             sidecar: sidecar)
            } catch {
                _error.send(("save", error))
                _history.log(kind: .save,
                             trigger: .save,
                             provider: option,
                             outcome: .failure(context: "save", message: error.localizedDescription),
                             sidecar: sidecar)
            }
        }
    }
    
    /// Performs a link clicked in `description`.
    func perform(_ link: Link) {
        switch link {
        case .retry:
            retry()
        case .signin, .logout:
            // Act on the readiness the user is looking at, a stale link is ignored by it
            try? _status.value?.readiness?.get().action(link)
        }
    }
    
    /// Removes all sync history on this Mac.
    func clearHistory() {
        lane.enqueue { [self] in _history.clear() }
    }
    
    /// Restarts the current remote provider: re-checks readiness, which triggers a fresh reconcile when ready.
    func retry() {
        guard let r = remote else { return }
        _error.send(nil)
        Task {
            do {
                try await r.pause()
                try await r.prepare()
            } catch {
                _error.send(("retry \(_approach.value.rawValue)", error))
            }
        }
    }
    
    func load() async -> String? {
        do {
            guard let document = try await _localDocument() else {
                return nil
            }
            guard let html = String(data: document, encoding: .utf8) else {
                throw SyncError.corruptData(document)
            }
            return html
        } catch {
            _error.send((#function, error))
            return nil
        }
    }
    
    // MARK: - Private
    
    /// Reconciles local with `remoteSidecar` of `provider` (registered as `option`) by timestamp, last writer wins.
    /// Logs a push or pull to history, a no-op isn't logged. Returns false if it failed, the error is already reported.
    @discardableResult
    private func reconcile(_ option: Option, provider: any RemoteProvider, remote remoteSidecar: Sidecar?, trigger: History.Record.Trigger) async -> Bool {
        // The operation under way, so a failure is logged against it
        var attempt: (History.Record.Kind, Sidecar)?
        
        func log(_ kind: History.Record.Kind, _ outcome: History.Record.Outcome, _ sidecar: Sidecar) {
            _history.log(kind: kind,
                         trigger: trigger,
                         provider: option,
                         outcome: outcome,
                         sidecar: sidecar)
        }
        
        func _push(sidecar: Sidecar) async throws {
            attempt = (.push, sidecar)
            guard let d = try await _localDocument(), d.count > 0 else {
                log(.push, .skip(reason: .emptyDocument), sidecar)
                return
            }
            try await provider.send(document: d, sidecar: sidecar)
            log(.push, .success, sidecar)
        }
        
        func _pull(sidecar: Sidecar) async throws {
            attempt = (.pull, sidecar)
            guard let d = try await _remoteDocument(provider) else {
                throw SyncError.fileNotFound(FileName.document)
            }
            guard d.count > 0 else {
                log(.pull, .skip(reason: .emptyDocument), sidecar)
                return
            }
            try await local.copy(document: d, sidecar: sidecar)
            log(.pull, .success, sidecar)
        }
        
        do {
            let localSidecar = try await _localSidecar()
            switch (localSidecar, remoteSidecar) {
            case (nil, nil):
                break
            case (let l?, nil):
                try await _push(sidecar: l)
            case (nil, let r?):
                try await _pull(sidecar: r)
            case (let l?, let r?):
                if l.uid == r.uid {
                    break
                } else if l.timestamp > r.timestamp {
                    try await _push(sidecar: l)
                } else {
                    try await _pull(sidecar: r)
                }
            }
            return true
        } catch {
            _error.send(("reconcile", error))
            // A local sidecar read failure happens before any push or pull, it isn't a history entry
            if let (kind, sidecar) = attempt {
                log(kind, .failure(context: "reconcile", message: error.localizedDescription), sidecar)
            }
            return false
        }
    }
    
    private func _localSidecar() async throws -> Sidecar? {
        do {
            return try await local.sidecar()
        } catch SyncError.fileNotFound {
            return nil
        } catch {
            throw error
        }
    }
    
    private func _localDocument() async throws -> Data? {
        do {
            return try await local.document()
        } catch SyncError.fileNotFound {
            return nil
        } catch {
            throw error
        }
    }
    
    private func _remoteSidecar(_ remote: Provider) async throws -> Sidecar? {
        do {
            return try await remote.sidecar()
        } catch SyncError.fileNotFound {
            return nil
        } catch {
            throw error
        }
    }
    
    private func _remoteDocument(_ remote: Provider) async throws -> Data? {
        do {
            return try await remote.document()
        } catch SyncError.fileNotFound {
            return nil
        } catch {
            throw error
        }
    }
}

// MARK: - Protocol & Types

extension Synchronizer {
    enum FileName {
        static let document = "nustash_index.html"
        static let sidecar = "nustash_index.html.sidecar.json"
    }
    
    enum Option: String, CaseIterable, Identifiable, Codable {
        var id: String { rawValue }
        case local
        case icloud
        case dropbox
        case baidupan
        
        var description: String {
            switch self {
            case .local: return "Local"
            case .icloud: return "iCloud"
            case .dropbox: return "Dropbox"
            case .baidupan: return "BaiduPan"
            }
        }
    }
    
    struct Status {
        let approach: Option
        /// nil for approaches without readiness, e.g. local
        let readiness: Result<any ProviderReadiness, Error>?
        /// Context and the latest sync error
        let error: (String, Error)?
        /// Whether `Link.retry` applies, i.e. the approach is remote
        let retryable: Bool
        
        var failed: Bool {
            if error != nil { return true }
            if case .failure = readiness { return true }
            return false
        }
        
        /// One-line approach and auth status, e.g. "Dropbox · Signed in as Ryan"
        var summary: String {
            switch readiness {
            case .success(let readiness):
                return "\(approach.description) · \(readiness.summarize())"
            case .failure:
                return "\(approach.description) · Not ready"
            case nil:
                return approach.description
            }
        }
        
        /// SF Symbol for the summary, an error icon on failure
        var symbol: String {
            failed ? "xmark.icloud.fill" : "arrow.clockwise.icloud.fill"
        }
        
        /// Full status with its readiness, error detail and action links, nil when there is nothing to say.
        var description: AttributedString? {
            var attr = AttributedString()
            switch readiness {
            case .success(let readiness):
                attr += readiness.describe()
            case .failure(let error):
                var eAttr = AttributedString(error.localizedDescription)
                eAttr.foregroundColor = .secondary
                attr += AttributedString("🚫 \(approach.description) is not ready due to error: ") + eAttr
            case nil:
                break
            }
            if let error = error {
                var eAttr = AttributedString("\n\n⚠️ An erro happened while \"\(error.0)\":\n")
                eAttr += AttributedString(error.1.localizedDescription)
                eAttr.foregroundColor = .secondary
                attr += eAttr
            }
            if failed, retryable {
                var rAttr = AttributedString(" Retry")
                rAttr.foregroundColor = Color(nsColor: .linkColor)
                rAttr.link = Synchronizer.Link.retry.url
                attr += rAttr
            }
            return attr.characters.isEmpty ? nil : attr
        }
    }
}
