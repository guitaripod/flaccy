import FlaccyCore
import Foundation
import MidgarCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Everything the chart share composer draws from, on iPhone, iPad and Mac. Each period's snapshot comes from the
/// Recap's own view model, so a period the Recap already showed is free; its covers are resolved once and its themes
/// worked out from them. Cards are drawn off the main thread and kept, so flipping back to a card is instant, and once
/// the card on screen is ready the other cards a tap away are drawn behind it.
final class ChartShareSession {

    nonisolated private struct Period: @unchecked Sendable {
        let data: RecapData
        let artwork: ChartShareArtwork
        let themes: [StoryTheme]
    }

    private let viewModel: ChartsViewModel
    private var periods: [ChartPeriod: Period] = [:]
    private var loading: [ChartPeriod: Task<Period, Never>] = [:]
    private var cards: [ChartShareRequest: PlatformImage] = [:]
    private var cardOrder: [ChartShareRequest] = []
    private var rendering: [ChartShareRequest: Task<PlatformImage?, Never>] = [:]
    private var prefetch: Task<Void, Never>?

    private static let cardLimit = 24

    init(viewModel: ChartsViewModel) {
        self.viewModel = viewModel
    }

    isolated deinit {
        prefetch?.cancel()
    }

    func data(for period: ChartPeriod) async -> RecapData {
        await load(period).data
    }

    func themes(for period: ChartPeriod) async -> [StoryTheme] {
        await load(period).themes
    }

    /// The card for `request` when it is already drawn, without waiting.
    func cachedCard(for request: ChartShareRequest) -> PlatformImage? {
        cards[request]
    }

    func card(for request: ChartShareRequest) async -> PlatformImage? {
        if let card = cards[request] { return card }
        if let running = rendering[request] { return await running.value }
        let period = await load(request.period)
        let themes = period.themes
        guard themes.indices.contains(request.themeIndex) else { return nil }
        let theme = themes[request.themeIndex]
        let task = Task.detached(priority: .userInitiated) { () -> PlatformImage? in
            let started = ContinuousClock.now
            let image = ChartCardRenderer.makeImage(kind: request.kind, data: period.data, artwork: period.artwork, theme: theme, format: request.format)
            MidgarLog.debug(
                "Chart card \(request.kind.rawValue) \(request.period.rawValue) drawn in \(started.duration(to: .now).formatted(.units(allowed: [.milliseconds])))",
                category: .performance
            )
            return image
        }
        rendering[request] = task
        let image = await task.value
        rendering[request] = nil
        if let image { keep(image, for: request) }
        return image
    }

    /// Draws, one at a time behind the card on screen, the cards one tap from it: the other kinds of the same period,
    /// then the same kind in the neighbouring periods, whose snapshots are loaded on the way.
    func prefetch(around request: ChartShareRequest) {
        prefetch?.cancel()
        prefetch = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled else { return }
            for neighbour in Self.neighbours(of: request) {
                guard !Task.isCancelled else { return }
                if self.cards[neighbour] == nil {
                    _ = await self.card(for: neighbour)
                }
            }
        }
    }

    nonisolated private static func neighbours(of request: ChartShareRequest) -> [ChartShareRequest] {
        let kinds = ChartShareKind.allCases.filter { $0 != request.kind }.map {
            ChartShareRequest(period: request.period, kind: $0, format: request.format, themeIndex: request.themeIndex)
        }
        let periods = ChartPeriod.allCases
        let position = periods.firstIndex(of: request.period) ?? 0
        let nearby = [position + 1, position - 1].filter(periods.indices.contains).map {
            ChartShareRequest(period: periods[$0], kind: request.kind, format: request.format, themeIndex: request.themeIndex)
        }
        return kinds + nearby
    }

    private func keep(_ image: PlatformImage, for request: ChartShareRequest) {
        if cards[request] == nil { cardOrder.append(request) }
        cards[request] = image
        while cardOrder.count > Self.cardLimit {
            cards[cardOrder.removeFirst()] = nil
        }
    }

    private func load(_ period: ChartPeriod) async -> Period {
        if let ready = periods[period] { return ready }
        if let running = loading[period] { return await running.value }
        let task = Task { [viewModel] () -> Period in
            let data = await viewModel.shareSnapshot(for: period)
            let index = await RecapLibraryIndexCache.shared.index()
            let artwork = await ChartShareArtwork.resolve(for: data, index: index)
            let seed = (data.topArtists.first?.name ?? "flaccy") + period.rawValue
            let themes = await Task.detached(priority: .userInitiated) {
                StoryTheme.all(seed: seed, backdrop: artwork.backdrop)
            }.value
            return Period(data: data, artwork: artwork, themes: themes)
        }
        loading[period] = task
        let ready = await task.value
        loading[period] = nil
        periods[period] = ready
        return ready
    }
}
