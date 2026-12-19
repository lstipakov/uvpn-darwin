// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the session, while connecting or connected
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI
import UvpnNet

struct ConnectionView: View {
    var status: SessionStatus
    var traffic: Traffic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                tile("Download", rate: traffic.rate.rx, total: traffic.totalRx, colour: Theme.download)
                tile("Upload", rate: traffic.rate.tx, total: traffic.totalTx, colour: Theme.upload)
            }
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Label11(text: "Last 60 seconds")
                    Spacer(minLength: 8)
                    Text("peak \(Format.rate(max(traffic.peak.rx, traffic.peak.tx)))")
                        .font(Theme.small).foregroundStyle(Theme.dim)
                }
                .padding([.horizontal, .top], 12)
                TrafficGraph(history: traffic.history).frame(height: Theme.graph).padding(12)
            }
            if !status.peers.isEmpty { PeersCard(peers: status.peers, rates: traffic.peers) }
        }
    }

    private func tile(_ label: String, rate: Double, total: UInt64, colour: Color) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 0) {
                Label11(text: label)
                Text(Format.rate(rate)).font(Theme.heading).foregroundStyle(colour).padding(.top, 6)
                    .contentTransition(.numericText(value: rate))
                    .animation(reduceMotion ? nil : .easeOut(duration: Theme.roll), value: rate)
                Text(Format.bytes(total)).font(Theme.small).foregroundStyle(Theme.dim).padding(.top, 2)
            }
            .padding(12)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(Format.rate(rate)), \(Format.bytes(total)) this session")
    }
}

/// The session's rates, received and sent, over the last 60 seconds.
struct TrafficGraph: View {
    var history: [Traffic.Rate]
    /// When the last sample came: the graph scrolls on from it, a sample's
    /// width a second, as on Windows, so it never jumps
    @State private var sampled = Date.distantPast
    /// While a new sample comes in: the timeline runs only then
    @State private var moving = false
    /// The sample the last one pushed out of the history: drawn past the
    /// left edge as it goes, so the line reaches that edge throughout
    @State private var gone: Traffic.Rate?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // still while the window is not in front, and once the sample is in
        TimelineView(.animation(minimumInterval: 1.0 / 30,
                                paused: reduceMotion || !moving || scenePhase != .active)) { tl in
            graph(phase: phase(at: tl.date))
        }
        .clipped()
        .onChange(of: history) { old, new in
            gone = old.count == Traffic.historyLength ? old.first : nil
            sampled = .now
            moving = !reduceMotion
        }
        .task(id: sampled) {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { moving = false }
        }
        .accessibilityHidden(true)
    }

    /// 0..1 of a sample's width since the last: a sample comes in from
    /// past the right edge and reaches it in a second, where it rests (1:
    /// the graph as it stands) until the next, however late
    private func phase(at now: Date) -> CGFloat {
        let t = now.timeIntervalSince(sampled)
        return reduceMotion || !moving || t < 0 ? 1 : CGFloat(min(t, 1))
    }

    private func graph(phase: CGFloat) -> some View {
        Canvas { ctx, size in
            let top = max(history.map { max($0.rx, $0.tx) }.max() ?? 0, 1)
            // the one gone first, a step before the oldest
            let drawn = (phase < 1 ? gone.map { [$0] } ?? [] : []) + history
            let first = Traffic.historyLength - history.count - (drawn.count - history.count)
            func line(_ v: KeyPath<Traffic.Rate, Double>) -> Path {
                Path { p in
                    for (i, r) in drawn.enumerated() {
                        let x = size.width * (CGFloat(i + first) + 1 - phase)
                            / CGFloat(Traffic.historyLength - 1)
                        let y = size.height * (1 - CGFloat(r[keyPath: v] / top))
                        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
            }
            ctx.stroke(line(\.rx), with: .color(Theme.download), lineWidth: 1.5)
            ctx.stroke(line(\.tx), with: .color(Theme.upload), lineWidth: 1.5)
        }
    }
}

struct PeersCard: View {
    var peers: [PeerStatus]
    var rates: [String: Traffic.Rate]
    @State private var open: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let up = peers.filter { $0.state == "up" }.count
        VStack(alignment: .leading, spacing: 8) {
            Label11(text: peers.isEmpty ? "Peers" : "Peers   \(up) / \(peers.count) up").padding(.leading, 4)
            Card {
                ForEach(Array(peers.enumerated()), id: \.element.name) { i, p in
                    if i > 0 { Divider().overlay(Theme.cardBorder).padding(.leading, 12) }
                    row(p)
                }
            }
            // rows that change places slide
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: peers.map(\.name))
        }
    }

    /// With 3 peers or fewer each is open; with more, the one tapped.
    private func isOpen(_ p: PeerStatus) -> Bool { peers.count <= 3 ? !open.contains(p.name) : open.contains(p.name) }

    private func row(_ p: PeerStatus) -> some View {
        let full = p.kind == "server" && p.redirect
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Circle().fill(dot(p.state)).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(Theme.body.weight(.semibold)).foregroundStyle(Theme.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text(p.kind == "mesh" ? "MESH" : full ? "FULL TUNNEL" : "SPLIT TUNNEL")
                        .font(Theme.labelFont).foregroundStyle(Theme.label)
                }
                Spacer(minLength: 8)
                Group {
                    if p.state == "up", let r = rates[p.name] {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("↓ \(Format.rate(r.rx))").foregroundStyle(Theme.download)
                                .contentTransition(.numericText(value: r.rx))
                            Text("↑ \(Format.rate(r.tx))").foregroundStyle(Theme.upload)
                                .contentTransition(.numericText(value: r.tx))
                        }
                    } else {
                        Text(stateText(p)).foregroundStyle(Theme.dim)
                    }
                }
                .font(Theme.small.monospacedDigit()).lineLimit(1).fixedSize()
                .animation(reduceMotion ? nil : .easeOut(duration: Theme.roll), value: rates[p.name])
            }
            if isOpen(p) { details(p).padding(.leading, 18) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .leading) {
            if full { Rectangle().fill(Theme.accent).frame(width: 3) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if peers.count > 3 { open = open.contains(p.name) ? [] : [p.name] }
            else if open.contains(p.name) { open.remove(p.name) } else { open.insert(p.name) }
        }
    }

    @ViewBuilder private func details(_ p: PeerStatus) -> some View {
        // three lines at most: the link, the addresses, the names
        VStack(alignment: .leading, spacing: 3) {
            let up = p.state == "up" ? p.uptime.map { "up \(Format.uptime($0))" } : nil
            // the remote is the name, as a rule: not said twice
            let link = [p.remote == p.name ? "" : p.remote, p.proto, up ?? ""].filter { !$0.isEmpty }
            if !link.isEmpty { detail(link.joined(separator: " · ")) }
            let net = [p.vpn4, p.vpn6].filter { !$0.isEmpty }
                + (p.routes.isEmpty ? [] : ["routes \(p.routes.joined(separator: ", "))"])
            if !net.isEmpty { detail(net.joined(separator: " · ")) }
            if !p.dns.isEmpty {
                detail(p.domains.isEmpty ? "DNS \(p.dns.joined(separator: ", ")) for all names"
                       : "DNS \(p.dns.joined(separator: ", ")) for \(p.domains.joined(separator: ", "))")
            }
        }
    }

    private func detail(_ s: String) -> some View {
        Text(s).font(Theme.small).foregroundStyle(Theme.dim).textSelection(.enabled)
    }

    private func dot(_ state: String) -> Color {
        switch state {
        case "up": Theme.accent
        case "connecting": Theme.warn
        default: Theme.idle
        }
    }

    private func stateText(_ p: PeerStatus) -> String {
        switch p.state {
        case "connecting": "connecting…"
        case "waiting": "waiting"
        case "down": p.retry.map { "retry in \($0) s" } ?? "down"
        default: p.state
        }
    }
}
