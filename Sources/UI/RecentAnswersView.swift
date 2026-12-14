import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct RecentAnswersView: View {
    private enum HistoryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case completed = "Completed"
        case errors = "Errors"
        case bookmarked = "Bookmarked"

        var id: String { rawValue }
    }

    @ObservedObject private var appState: AppState
    private let canRegenerate: Bool
    private let regenerateHelp: String
    private let onRegenerate: (QAItem) -> Void

    @State private var searchText: String = ""
    @State private var activeFilter: HistoryFilter = .all
    @State private var selectedID: UUID?
    @State private var copiedItemID: UUID?
    @State private var copiedAllFeedback: Bool = false
    @State private var exportedMarkdownFeedback: String? = nil

    public init(
        appState: AppState,
        canRegenerate: Bool,
        regenerateHelp: String,
        onRegenerate: @escaping (QAItem) -> Void
    ) {
        self.appState = appState
        self.canRegenerate = canRegenerate
        self.regenerateHelp = regenerateHelp
        self.onRegenerate = onRegenerate
    }

    private var allSessionItems: [QAItem] {
        var combined = appState.history
        if let active = appState.activeQA, !combined.contains(where: { $0.id == active.id }) {
            combined.insert(active, at: 0)
        }
        return combined
    }

    private var filteredItems: [QAItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allSessionItems.filter { item in
            let matchesFilter: Bool
            switch activeFilter {
            case .all:
                matchesFilter = true
            case .completed:
                matchesFilter = item.status == .completed
            case .errors:
                if case .error = item.status {
                    matchesFilter = true
                } else {
                    matchesFilter = false
                }
            case .bookmarked:
                matchesFilter = item.isBookmarked
            }
            guard matchesFilter else { return false }
            guard !query.isEmpty else { return true }
            return item.question.lowercased().contains(query)
                || item.answer.lowercased().contains(query)
                || (item.providerLabel?.lowercased().contains(query) ?? false)
                || (item.sourceLabel?.lowercased().contains(query) ?? false)
        }
    }

    private var selectedItem: QAItem? {
        if let selectedID, let exact = filteredItems.first(where: { $0.id == selectedID }) {
            return exact
        }
        return filteredItems.first
    }

    public var body: some View {
        GeometryReader { proxy in
            let workspaceWidth = proxy.size.width
            VStack(spacing: 12) {
                searchAndActionsBar
                filterAndRetentionBar

                if allSessionItems.isEmpty {
                    emptyHistoryState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredItems.isEmpty {
                    noMatchesState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    masterDetailContent(workspaceWidth: workspaceWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.surface)
        }
        .onAppear {
            if selectedID == nil {
                selectedID = filteredItems.first?.id
            }
        }
        .onChange(of: allSessionItems.map(\.id)) { _, ids in
            if let selectedID, ids.contains(selectedID) { return }
            selectedID = ids.first
        }
        .onChange(of: filteredItems.map(\.id)) { _, ids in
            if let selectedID, ids.contains(selectedID) { return }
            selectedID = ids.first
        }
        .onKeyPress(.upArrow) {
            moveSelection(offset: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(offset: 1)
            return .handled
        }
    }

    private func moveSelection(offset: Int) {
        let items = filteredItems
        guard !items.isEmpty else { return }
        guard let currentID = selectedItem?.id,
              let index = items.firstIndex(where: { $0.id == currentID }) else {
            selectedID = items.first?.id
            return
        }
        let target = min(max(0, index + offset), items.count - 1)
        selectedID = items[target].id
    }

    // MARK: - Search & Action Bar

    private var searchAndActionsBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                searchField
                actionButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                searchField
                HStack(spacing: 8) {
                    actionButtons
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.mutedText)

            TextField("Search retained Q&A items...", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundColor(Theme.onSurface)

            if !searchText.isEmpty {
                Button(action: { searchText = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.mutedText)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 10, borderColor: Theme.borderSubtle)
    }

    private var actionButtons: some View {
        HStack(spacing: 7) {
            Button(action: copyAllItems) {
                HStack(spacing: 5) {
                    Image(systemName: copiedAllFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(copiedAllFeedback ? Theme.tertiaryGreen : Theme.onSurfaceVariant)
                    Text(copiedAllFeedback ? "Copied" : "Copy All")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.onSurface)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .stitchCard(background: Theme.surfaceContainer, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(filteredItems.isEmpty)
            .opacity(filteredItems.isEmpty ? 0.5 : 1)
            .help("Copy visible Q&A items to clipboard.")

            Button(action: exportMarkdown) {
                HStack(spacing: 5) {
                    Image(systemName: exportedMarkdownFeedback != nil ? "checkmark" : "arrow.down.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(exportedMarkdownFeedback != nil ? Theme.tertiaryGreen : Theme.primaryLight)
                    Text(exportedMarkdownFeedback ?? "Export .md")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.onSurface)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .stitchCard(background: Theme.surfaceContainer, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(filteredItems.isEmpty)
            .opacity(filteredItems.isEmpty ? 0.5 : 1)
            .help("Save retained Q&A items as a Markdown (.md) file.")

            Button(action: {
                appState.clearHistory()
                selectedID = nil
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Clear History")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(Theme.errorCoral)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .stitchCard(
                    background: Theme.surfaceContainer,
                    cornerRadius: 8,
                    borderColor: Theme.errorCoral.opacity(0.28)
                )
            }
            .buttonStyle(.plain)
            .disabled(appState.history.isEmpty)
            .opacity(appState.history.isEmpty ? 0.45 : 1)
            .help("Clear all retained answers from volatile RAM.")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Filter Chips & RAM Retention Row

    private var filterAndRetentionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                filterChipsRow
                Spacer(minLength: 8)
                ramRetentionCounter
            }
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    filterChipsRow
                }
                ramRetentionCounter
            }
        }
    }

    private var filterChipsRow: some View {
        HStack(spacing: 7) {
            ForEach(HistoryFilter.allCases) { filter in
                let isSelected = activeFilter == filter
                let count = count(for: filter)
                Button(action: { activeFilter = filter }) {
                    HStack(spacing: 6) {
                        filterIndicator(for: filter, isSelected: isSelected)
                        Text(filter.rawValue)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        Text("\(count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                isSelected ? Color.white.opacity(0.22) : Theme.surfaceHighest,
                                in: Capsule()
                            )
                    }
                    .foregroundColor(isSelected ? .white : Theme.onSurfaceVariant)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isSelected ? Theme.primaryBlue : Theme.surfaceContainer,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isSelected ? Theme.primaryBlue : Theme.borderSubtle, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var ramRetentionCounter: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Theme.tertiaryGreen)
                .frame(width: 6, height: 6)
            Text("\(allSessionItems.count) in RAM · Zero disk writes")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.onSurfaceVariant)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 8, borderColor: Theme.borderSubtle)
    }

    @ViewBuilder
    private func filterIndicator(for filter: HistoryFilter, isSelected: Bool) -> some View {
        switch filter {
        case .all:
            EmptyView()
        case .completed:
            Circle()
                .fill(isSelected ? Color.white : Theme.tertiaryGreen)
                .frame(width: 6, height: 6)
        case .errors:
            Circle()
                .fill(isSelected ? Color.white : Theme.errorCoral)
                .frame(width: 6, height: 6)
        case .bookmarked:
            Image(systemName: "bookmark.fill")
                .font(.system(size: 10))
                .foregroundColor(isSelected ? .white : Theme.warningAmber)
        }
    }

    private func count(for filter: HistoryFilter) -> Int {
        switch filter {
        case .all:
            return allSessionItems.count
        case .completed:
            return allSessionItems.filter { $0.status == .completed }.count
        case .errors:
            return allSessionItems.filter {
                if case .error = $0.status { return true }
                return false
            }.count
        case .bookmarked:
            return allSessionItems.filter(\.isBookmarked).count
        }
    }

    // MARK: - Master-Detail Split

    private func masterDetailContent(workspaceWidth: CGFloat) -> some View {
        let listWidth: CGFloat = workspaceWidth >= 740 ? 286 : max(210, workspaceWidth * 0.38)

        return HStack(alignment: .top, spacing: 14) {
            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(filteredItems) { item in
                        historyListCard(item, isSelected: selectedItem?.id == item.id)
                    }
                }
                .padding(.bottom, 8)
            }
            .frame(width: listWidth)

            if let current = selectedItem {
                detailInspector(current)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func historyListCard(_ item: QAItem, isSelected: Bool) -> some View {
        let badge = statusBadgeInfo(for: item)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(badge.color)
                        .frame(width: 5.5, height: 5.5)
                    Text(item.providerLabel ?? badge.label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(badge.color)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Theme.surfaceLowest, in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Spacer(minLength: 4)

                Button(action: { appState.toggleBookmark(for: item.id) }) {
                    Image(systemName: item.isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 11.5))
                        .foregroundColor(item.isBookmarked ? Theme.warningAmber : Theme.mutedText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.isBookmarked ? "Remove bookmark" : "Bookmark answer")

                Text(item.timestamp, format: .dateTime.hour().minute())
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Text(item.question)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.onSurface)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Text(answerPreview(for: item))
                .font(.system(size: 11.5))
                .foregroundColor(Theme.onSurfaceVariant)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                if let source = item.sourceLabel, !source.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.primaryLight)
                        Text(source)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.mutedText)
                            .lineLimit(1)
                    }
                } else {
                    Text(badge.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.mutedText)
                }

                Spacer(minLength: 4)

                if appState.activeQA?.id == item.id {
                    Text("LIVE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Theme.tertiaryGreen)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.tertiaryGreen.opacity(0.14), in: Capsule())
                }

                if item.isBookmarked {
                    Text("Pinned")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.warningAmber)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.warningAmber.opacity(0.14), in: Capsule())
                }
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stitchCard(
            background: isSelected ? Theme.surfaceHigh : Theme.surfaceContainer,
            cornerRadius: 12,
            borderColor: isSelected ? Theme.primaryBlue.opacity(0.65) : Theme.borderSubtle,
            lineWidth: isSelected ? 1.2 : 1
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            selectedID = item.id
        }
    }

    // MARK: - Detail Inspector

    private func detailInspector(_ item: QAItem) -> some View {
        let badge = statusBadgeInfo(for: item)
        let isActiveItem = appState.activeQA?.id == item.id
        let bufferIndex = (allSessionItems.firstIndex(where: { $0.id == item.id }) ?? 0) + 1

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Metadata + Top Actions
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            detailBadges(item: item, badge: badge)
                            Spacer(minLength: 6)
                            detailHeaderActions(item)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            detailBadges(item: item, badge: badge)
                            detailHeaderActions(item)
                        }
                    }

                    // Question Headline
                    Text(item.question)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(Theme.onSurface)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    // Timestamp + Source Subtitle
                    HStack(spacing: 8) {
                        Text("Captured \(item.timestamp.formatted(date: .abbreviated, time: .shortened))")
                        if let source = item.sourceLabel, !source.isEmpty {
                            Text("·")
                            Text("Source: \(source)")
                                .foregroundColor(Theme.onSurface)
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.mutedText)

                    Divider()
                        .overlay(Theme.borderSubtle)

                    // Answer Body
                    VStack(alignment: .leading, spacing: 12) {
                        if !item.answer.isEmpty {
                            MarkdownAnswerView(text: item.answer, fontSize: 13.5, lineSpacing: 4)
                                .foregroundColor(Theme.onSurface)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        switch item.status {
                        case .detecting:
                            statusNotice(
                                icon: "sparkles",
                                color: Theme.secondaryViolet,
                                text: "Question captured without an answer yet. Select Re-synthesize to generate one."
                            )
                        case .generating:
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Generating answer…")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(Theme.onSurfaceVariant)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .stitchCard(background: Theme.surfaceLowest, cornerRadius: 10, borderColor: Theme.borderSubtle)
                        case .completed:
                            if item.answer.isEmpty {
                                statusNotice(
                                    icon: "text.bubble",
                                    color: Theme.mutedText,
                                    text: "No answer text was returned. Select Re-synthesize to try again."
                                )
                            }
                        case .error(let message):
                            statusNotice(
                                icon: "exclamationmark.triangle.fill",
                                color: Theme.errorCoral,
                                text: message
                            )
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
                .overlay(Theme.borderSubtle)

            // Detail Footer Bar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.tertiaryGreen)
                    Text(isActiveItem ? "Active Turn · Volatile RAM" : "#\(bufferIndex) · Volatile RAM")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 6)

                if !isActiveItem {
                    Button(action: {
                        appState.deleteHistoryItem(id: item.id)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                            Text("Remove")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(Theme.errorCoral)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .stitchCard(
                            background: Theme.surfaceHigh,
                            cornerRadius: 8,
                            borderColor: Theme.errorCoral.opacity(0.28)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Remove this item from session history.")
                }

                Button(action: { appState.toggleBookmark(for: item.id) }) {
                    HStack(spacing: 4.5) {
                        Image(systemName: item.isBookmarked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 11))
                            .foregroundColor(item.isBookmarked ? Theme.warningAmber : Theme.onSurfaceVariant)
                        Text(item.isBookmarked ? "Bookmarked" : "Bookmark")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.onSurface)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .stitchCard(background: Theme.surfaceHigh, cornerRadius: 8, borderColor: Theme.borderSubtle)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(Theme.surfaceLow)
        }
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 16, borderColor: Theme.borderMedium)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func detailBadges(item: QAItem, badge: (label: String, color: Color)) -> some View {
        HStack(spacing: 5) {
            StitchStatusPill(item.providerLabel ?? badge.label, color: badge.color, showDot: true)
            if item.providerLabel != nil {
                StitchStatusPill(badge.label, color: badge.color)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func detailHeaderActions(_ item: QAItem) -> some View {
        HStack(spacing: 6) {
            Button(action: { copySingleItem(item) }) {
                HStack(spacing: 4.5) {
                    Image(systemName: copiedItemID == item.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundColor(copiedItemID == item.id ? Theme.tertiaryGreen : Theme.onSurfaceVariant)
                    Text(copiedItemID == item.id ? "Copied" : "Copy")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.onSurface)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .stitchCard(background: Theme.surfaceHigh, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(item.answer.isEmpty)
            .opacity(item.answer.isEmpty ? 0.5 : 1)
            .help("Copy full answer to clipboard.")

            Button(action: { onRegenerate(item) }) {
                HStack(spacing: 4.5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Re-synthesize")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 9.5)
                .padding(.vertical, 5.5)
                .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canRegenerate || item.status == .generating)
            .opacity((!canRegenerate || item.status == .generating) ? 0.45 : 1)
            .help(regenerateHelp)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func statusNotice(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(color)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundColor(color == Theme.errorCoral ? Theme.errorCoral : Theme.onSurfaceVariant)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stitchCard(background: color.opacity(0.09), cornerRadius: 10, borderColor: color.opacity(0.28))
    }

    // MARK: - Empty States

    private var emptyHistoryState: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 30, weight: .medium))
                .foregroundColor(Theme.primaryLight)
                .frame(width: 56, height: 56)
                .background(Theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.borderSubtle, lineWidth: 1)
                )

            Text("No recent answers in session RAM")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Theme.onSurface)

            Text("Dismiss an answer in Live Session or complete follow-up queries to inspect them here. Retained answers stay strictly in memory until you quit or sign out.")
                .font(.system(size: 12.5))
                .foregroundColor(Theme.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(32)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 16, borderColor: Theme.borderSubtle)
    }

    private var noMatchesState: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(Theme.mutedText)

            Text("No matching answers")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.onSurface)

            Text("Adjust your search query or switch filters to see retained items.")
                .font(.system(size: 12.5))
                .foregroundColor(Theme.onSurfaceVariant)

            Button(action: {
                searchText = ""
                activeFilter = .all
            }) {
                Text("Reset Filters")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(32)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 16, borderColor: Theme.borderSubtle)
    }

    // MARK: - Helpers & Clipboard Actions

    private func statusBadgeInfo(for item: QAItem) -> (label: String, color: Color) {
        switch item.status {
        case .completed:
            return ("Completed", Theme.tertiaryGreen)
        case .generating:
            return ("Generating", Theme.primaryLight)
        case .detecting:
            return ("Detected", Theme.secondaryViolet)
        case .error:
            return ("Error", Theme.errorCoral)
        }
    }

    private func answerPreview(for item: QAItem) -> String {
        let trimmed = item.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed.replacingOccurrences(of: "\n", with: " ")
        }
        switch item.status {
        case .detecting:
            return "Question detected. Ready to synthesize an answer."
        case .generating:
            return "Generating response…"
        case .completed:
            return "No answer content available."
        case .error(let message):
            return message
        }
    }

    private func copySingleItem(_ item: QAItem) {
        guard !item.answer.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.answer, forType: .string)
        copiedItemID = item.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedItemID == item.id {
                copiedItemID = nil
            }
        }
    }

    private func copyAllItems() {
        let items = filteredItems
        guard !items.isEmpty else { return }
        let combined = items.map { item in
            let body = item.answer.isEmpty ? answerPreview(for: item) : item.answer
            return "Q: \(item.question)\n\(body)"
        }.joined(separator: "\n\n---\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(combined, forType: .string)
        copiedAllFeedback = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copiedAllFeedback = false
        }
    }

    private func exportMarkdown() {
        let items = filteredItems
        guard !items.isEmpty else { return }
        let header = "# MyCluely Session Q&A Export\n\nRetained items: \(items.count)\n"
        let sections = items.enumerated().map { index, item in
            let metaParts = [
                item.timestamp.formatted(date: .abbreviated, time: .shortened),
                item.providerLabel,
                item.sourceLabel
            ].compactMap { $0 }.filter { !$0.isEmpty }
            let metaLine = metaParts.joined(separator: " · ")
            let body = item.answer.isEmpty ? "_\(answerPreview(for: item))_" : item.answer
            return "## \(index + 1). \(item.question)\n\n*\(metaLine)*\n\n\(body)"
        }.joined(separator: "\n\n---\n\n")
        let markdown = "\(header)\n\(sections)\n"

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd-HHmm"
        let defaultName = "MyCluely-Session-\(dateFormatter.string(from: Date())).md"

        let panel = NSSavePanel()
        panel.title = "Export Retained Answers"
        panel.nameFieldStringValue = defaultName
        panel.canCreateDirectories = true
        if let mdType = UTType(filenameExtension: "md") {
            panel.allowedContentTypes = [mdType, .plainText]
        } else {
            panel.allowedContentTypes = [.plainText]
        }

        let response = panel.runModal()
        guard response == .OK, let destinationURL = panel.url else { return }
        do {
            try Data(markdown.utf8).write(to: destinationURL, options: .atomic)
            exportedMarkdownFeedback = "Saved .md"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                exportedMarkdownFeedback = nil
            }
        } catch {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(markdown, forType: .string)
            exportedMarkdownFeedback = "Copied MD"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                exportedMarkdownFeedback = nil
            }
        }
    }
}
