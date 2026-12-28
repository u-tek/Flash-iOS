/*
 * BedsideView.swift — the phone on the bedside table while it works through the night: a
 * clock, what it's doing, and a line of light along the bottom that grows with the work. On
 * the half-folded Duo the clock is on one half and the list on the other. After a few
 * seconds everything but the clock goes and the screen turns down; a tap brings it back.
 */

import SwiftUI
import HubKit

struct BedsideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @Environment(AppRouter.self) private var router
    @State private var tonight = Tonight.shared
    @State private var awake = true
    @State private var dozing: Task<Void, Never>?
    /// the screen's own brightness, to give back
    @State private var brightness: CGFloat?
    @State private var stopping = false

    private var wide: Bool { sizeClass == .regular }
    private var isOver: Bool { !tonight.isRunning }

    var body: some View {
        TimelineView(.everyMinute) { t in
            ZStack {
                Color.black.ignoresSafeArea()
                light
                layout(t.date)
            }
            .contentShape(Rectangle())
            .onTapGesture { wake() }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .animation(.easeInOut(duration: awake ? 0.4 : 1.2), value: awake)
        .onAppear { wake() }
        .onDisappear { dozing?.cancel(); restore() }
        .onChange(of: phase) { _, p in if p == .active { wake() } else { restore() } }
    }

    @ViewBuilder private func layout(_ now: Date) -> some View {
        if wide {
            TwoSides(laptop: true) { _ in
                clock(now, size: 148).frame(maxWidth: .infinity)
            } second: { way in
                list(now, most: way == .laptop ? 3 : 5).frame(maxWidth: 420, alignment: .leading).padding(.horizontal, way == .none ? 48 : Theme.Space.page).frame(maxWidth: .infinity)
            }
            .padding(.bottom, 40)
        } else {
            VStack(spacing: 0) {
                clock(now, size: 112).frame(maxHeight: .infinity)
                list(now).padding(.horizontal, Theme.Space.page).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func list(_ now: Date, most: Int = 5) -> some View {
        jobs(now, most: most).opacity(awake ? 1 : 0).allowsHitTesting(awake).accessibilityHidden(!awake)
    }

    // MARK: the clock

    private func clock(_ now: Date, size: CGFloat) -> some View {
        // a few points off each minute, so the same pixels aren't lit all night
        let minute = Calendar.current.component(.minute, from: now)
        return VStack(spacing: Theme.Space.l) {
            Text(now, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                .font(.system(size: size, weight: .ultraLight)).tracking(-size * 0.05).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(under(now)).font(.system(size: 19)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                .opacity(awake ? 1 : 0)
        }
        .offset(x: CGFloat(minute % 5 - 2) * 3, y: CGFloat(minute % 7 - 3) * 2)
        .opacity(awake ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }

    private func under(_ now: Date) -> String {
        if isOver { return battery }
        if let w = tonight.waiting { return Self.words(w) }
        guard let s = left(now) else { return "Working" }
        return "Done in \(NightPlan.length(s))"
    }

    /// From how it's gone so far once that says something, or from the plan.
    private func left(_ now: Date) -> Double? {
        let k = tonight.progress
        if let b = tonight.began, let s = NightPlan.remaining(progress: k, seconds: now.timeIntervalSince(b)) { return s }
        let all = UIDemo.isOn ? 348 * 60 : tonight.seconds
        return all > 0 ? all * (1 - k) : nil
    }

    private var battery: String {
        guard let b = PhoneState.now.battery else { return "All done" }
        return b >= 0.99 ? "Fully charged" : "\(Int(b * 100))% charged"
    }

    static func words(_ w: NightRules.Wait) -> String {
        switch w {
        case .tooHot: return "Cooling down"
        case .unplugged: return "Plug in to carry on"
        case .lowBattery: return "Battery low"
        case .offline: return "Waiting for a connection"
        }
    }

    // MARK: the list

    private func jobs(_ now: Date, most: Int) -> some View {
        let morning = (4..<12).contains(Calendar.current.component(.hour, from: now))
        let ran = tonight.jobs.filter { $0.isOn }
        return VStack(alignment: .leading, spacing: 0) {
            Text(!isOver ? "Working" : morning ? "Good morning" : "All done")
                .font(.system(size: 30, weight: .semibold)).tracking(-0.8)
                .padding(.bottom, Theme.Space.l)
                .accessibilityAddTraits(.isHeader)
            ForEach(ran.prefix(most)) { row($0) }
            HStack(spacing: Theme.Space.m) {
                if isOver {
                    if let j = ran.first(where: { $0.state == .done }) {
                        button(action(j), main: true) { open(j) }
                    }
                    button("Close", main: !ran.contains { $0.state == .done }) { dismiss() }
                } else {
                    button("Stop", main: false) { stopping = true }
                    button("Use the phone", main: false) { dismiss() }
                }
            }
            .padding(.top, Theme.Space.xxl)
        }
        .confirmationDialog("Stop for tonight?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Stop", role: .destructive) { tonight.stop(); dismiss() }
        }
    }

    private func row(_ j: NightJob) -> some View {
        let done = j.state == .done
        return VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
            HStack(spacing: Theme.Space.l) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Resume.name(j)).font(.system(size: 19, weight: .medium)).lineLimit(1)
                    Text(detail(j)).font(.system(size: 16)).monospacedDigit().foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if done { Image(systemName: "checkmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color(hex: 0x5BE38A)).transition(.opacity) }
            }
            .padding(.vertical, Theme.Space.l)
        }
        .contentShape(Rectangle())
        .onTapGesture { if done, awake { open(j) } else { wake() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(done ? .isButton : [])
    }

    private func detail(_ j: NightJob) -> String {
        if j.id == tonight.current { return tonight.waiting.map(Self.words) ?? tonight.doing ?? "Starting" }
        switch j.state {
        case .done: return NightResult.line(j)
        case .failed(let why): return why
        case .waiting: return isOver ? "Not done" : "Next"
        }
    }

    private func action(_ j: NightJob) -> String {
        switch j.work {
        case .research: return "Read the report"
        case .read: return "Ask about it"
        case .learn: return "Try it"
        case .exam: return "Judge it"
        }
    }

    private func open(_ j: NightJob) {
        guard let page = NightResult.page(j) else { return }
        tonight.seen(j.id)
        dismiss()
        router.open(page)
    }

    private func button(_ title: String, main: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(main ? .black : .white)
                .padding(.horizontal, Theme.Space.xl + 4).frame(height: 52)
                .background(.white.opacity(main ? 0.96 : 0.12), in: Pill())
                .contentShape(Pill())
        }
        .buttonStyle(.press)
        .layoutPriority(main ? 1 : 0)
    }

    // MARK: the light

    /// A band of colour along the bottom edge, as long as what's done. Two gradients, no
    /// blur, and still: it only moves when the work does.
    private var light: some View {
        GeometryReader { g in
            let k = isOver ? 1 : tonight.progress
            LinearGradient(colors: [Theme.Glows.thinking.a.opacity(0.75), Theme.Glows.writing.a.opacity(0.9)], startPoint: .leading, endPoint: .trailing)
                .mask {
                    LinearGradient(colors: [.clear, .black.opacity(0.25), .black], startPoint: .top, endPoint: .bottom)
                        .mask(alignment: .leading) {
                            HStack(spacing: 0) {
                                Rectangle()
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 140)
                            }
                            .frame(width: max(60, g.size.width * k + (k >= 1 ? 140 : 40)))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                }
                .frame(height: 120)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(.easeInOut(duration: 1.5), value: k)
        }
        .ignoresSafeArea()
        .opacity(awake ? 0.7 : 0.42)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: awake and dozing

    private func wake() {
        restore()
        awake = true
        dozing?.cancel()
        guard !UIDemo.isOn else { return }
        dozing = Task {
            try? await Task.sleep(for: .seconds(isOver ? 20 : 6))
            guard !Task.isCancelled, !stopping else { return }
            awake = false
            if let s = screen, brightness == nil {
                brightness = s.brightness
                s.brightness = min(s.brightness, 0.12)
            }
        }
    }

    private func restore() {
        guard let b = brightness else { return }
        screen?.brightness = b
        brightness = nil
    }

    private var screen: UIScreen? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first }
}
