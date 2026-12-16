/*
 * LeaderboardView.swift — your own model ranking: thumbs up/down you gave,
 * answers you asked again, measured speed, tokens and spend, per model.
 */

import SwiftUI
import HubKit

struct LeaderboardView: View {
    @Environment(ConversationStore.self) private var store
    @State private var ratings = ModelRatings.shared
    @State private var sort: Sort = .liked
    @State private var confirmReset = false

    enum Sort: String, CaseIterable, Identifiable {
        case liked = "Liked", speed = "Speed", used = "Most used", cost = "Cost"
        var id: String { rawValue }
    }

    private var rows: [ModelRatings.Row] {
        let all = ratings.leaderboard(conversations: store.conversations, spend: SpendLedger.shared.entries)
        switch sort {
        case .liked: return all.sorted { ($0.score, $0.answers) > ($1.score, $1.answers) }
        case .speed: return all.sorted { ($0.speed ?? -1) > ($1.speed ?? -1) }
        case .used: return all.sorted { $0.answers > $1.answers }
        case .cost:
            return all.sorted { a, b in
                (a.usd ?? 0) / Double(max(a.answers, 1)) < (b.usd ?? 0) / Double(max(b.answers, 1))
            }
        }
    }

    var body: some View {
        let list = rows
        List {
            Section {
                Picker("Sort by", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("Built from your thumbs up and down on answers, how often you tapped Regenerate, and the speed, tokens and cost recorded with each answer. Nothing leaves your phone.")
            }

            if list.isEmpty {
                ContentUnavailableView("No answers yet", systemImage: "trophy",
                                       description: Text("Chat with a few models, then rate answers with the thumbs under each one."))
            }

            Section {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                    LeaderboardRow(rank: i + 1, row: r)
                }
            }

            if !list.isEmpty {
                Section {
                    Button("Clear ratings", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Removes your thumbs and Regenerate counts. Speed and usage come from your chats and stay.")
                }
            }
        }
        .navigationTitle("Your leaderboard")
        .confirmationDialog("Clear all ratings?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Clear ratings", role: .destructive) { ratings.reset() }
        }
    }
}

private struct LeaderboardRow: View {
    let rank: Int
    let row: ModelRatings.Row

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.l) {
            Text("\(rank)").font(Theme.Typography.title).monospacedDigit()
                .foregroundStyle(rank <= 3 ? Theme.Palette.accent : .secondary)
                .frame(minWidth: 24)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(row.model).font(.headline).lineLimit(1)
                HStack(spacing: Theme.Space.m) {
                    if row.up + row.down > 0 {
                        Label("\(row.up)", systemImage: "hand.thumbsup")
                        Label("\(row.down)", systemImage: "hand.thumbsdown")
                    }
                    if row.redos > 0 { Label("\(row.redos)", systemImage: "arrow.clockwise") }
                    if let s = row.speed { Text(String(format: "%.1f tok/s", s)) }
                }
                .font(Theme.Typography.meta).foregroundStyle(.secondary)
                HStack(spacing: Theme.Space.m) {
                    Text("\(row.answers) answer\(row.answers == 1 ? "" : "s")")
                    if row.outputTokens > 0 { Text("\(SpendLedger.tokens(row.outputTokens)) tokens out") }
                    if let usd = row.usd { Text(SpendLedger.money(usd)) }
                }
                .font(Theme.Typography.meta).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if let liked = row.liked {
                Text("\(Int((liked * 100).rounded()))%")
                    .font(.callout.weight(.semibold)).monospacedDigit()
                    .accessibilityLabel("\(Int((liked * 100).rounded())) percent liked")
            }
        }
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .combine)
    }
}
