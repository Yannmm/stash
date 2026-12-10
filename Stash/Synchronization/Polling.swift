//
//  Polling.swift
//  Stash
//
//  Created by Yan Meng on 2026/8/22.
//

import Foundation

extension Synchronizer {
    /// Ticks every `polinterval` for remotes without push notifications. A tick only signals "check now",
    /// the Synchronizer reads the remote sidecar on its lane so the read can't go stale behind a push.
    protocol Polling: AnyObject {
        var poltask: Task<Void, Never>? { get set }
        
        var polinterval: Duration { get }
        
        func startpol()
        
        func pausepol()
        
        func onTick()
    }
}

extension Synchronizer.Polling {
    var polinterval: Duration { .seconds(10) }
    
    func startpol() {
        guard poltask == nil else { return }
        poltask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.onTick()
                try? await Task.sleep(for: self.polinterval)
            }
        }
    }
    
    func pausepol() {
        poltask?.cancel()
        poltask = nil
    }
}
