//
//  ConnectView.swift
//  OwOTrack WatchOS
//
//  The watch app, in three pages: tracking (status, Connect, resets),
//  settings (server, magnetometer, saving workouts) and details (permissions, iPhone, battery, log).
//  The watch tracks through the iPhone app (RelayClient). A saved workout is summed up when tracking ends.
//

import SwiftUI
import Combine
import WatchKit
import HealthKit

struct ConnectView: View {
    @ObservedObject var model: ConnectionModel
    @ObservedObject private var workout = WorkoutRecorder.shared

    var body: some View {
        TabView {
            TrackingPage(model: model)
            SettingsPage(model: model)
            DetailsPage(model: model)
        }
        .pagedVertically()
        .sheet(item: $workout.shownSummary) { summary in
            WorkoutSummaryView(summary: summary)
        }
        .confirmationDialog("Several servers answered", isPresented: choosingServer, titleVisibility: .visible) {
            ForEach(model.serverChoices) { server in
                Button([server.address, server.type.name].compactMap { $0 }.joined(separator: " · ")) {
                    model.chooseServer(server)
                }
            }
        }
    }

    //several servers answered the search: pick one
    private var choosingServer: Binding<Bool> {
        Binding(get: { !model.serverChoices.isEmpty }, set: { shown in
            if !shown {
                model.chooseServer(nil)
            }
        })
    }
}

// MARK: tracking

private struct TrackingPage: View {
    @ObservedObject var model: ConnectionModel
    @Environment(\.isLuminanceReduced) private var wristDown     //always-on display: only the status
    //the spinner and the symbols sit in the same box, one title line high, so they're centered on the title's
    //first line in every state (also when a failure message wraps)
    private let lineHeight = UIFont.preferredFont(forTextStyle: .headline).lineHeight

    var body: some View {
        //the buttons at the bottom; if a long failure message doesn't leave room for that (small watches),
        //the page scrolls instead of cutting the message short
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                indicator
                    .frame(width: lineHeight, height: lineHeight)
                Text(title)
                    .font(.headline)
                    .foregroundColor(color)
                    .fixedSize(horizontal: false, vertical: true)      //all its lines
            }
            detail
                .font(.footnote)
                .foregroundColor(.secondary)
            if !wristDown {
                Spacer(minLength: 4)
                Button {
                    model.connectPressed()
                } label: {
                    Text(model.canDisconnect ? "Disconnect" : "Connect")
                        .frame(maxWidth: .infinity)
                }
                .tint(model.canDisconnect ? .red : .green)
                .disabled(model.isConnecting || model.isSearching)
                if case .failed = model.status, model.offersSearch {
                    SearchButton(model: model, thenConnect: true)       //the server may have a new address
                }
                if model.isConnected && model.serverType == .slimeVR {
                    HStack(spacing: 6) {
                        Button("Yaw reset") {
                            model.requestReset(yaw: true)
                        }
                        .doubleTapPresses()
                        Button("Full reset") {
                            model.requestReset(yaw: false)
                        }
                    }
                    .font(.footnote)
                }
            }
        }
        .scenePadding(.horizontal)      //the watch's standard side margins, which its buttons keep anyway
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var indicator: some View {
        if model.isConnecting || model.isReconnecting || model.isSearching {
            ProgressView()
                .scaleEffect(0.85)      //the watch's spinner is bigger than a symbol
        } else {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundColor(color)
        }
    }

    private var title: String {
        return model.status.title
    }

    private var color: Color {
        switch model.status {
        case .notConnected: return .secondary
        case .searching, .connecting: return .primary
        case .connected: return .green
        case .reconnecting: return .orange
        case .failed, .error: return .red
        }
    }

    private var symbol: String {
        switch model.status {
        case .connected: return "checkmark.circle.fill"
        case .failed, .error: return "exclamationmark.triangle.fill"
        default: return "circle"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.status {
        case .notConnected:
            Text("Tracks through your iPhone")
        case .searching:
            Text("Your iPhone searches its Wi-Fi")
        case .connecting:
            Text("\(model.ip) · via iPhone")
        case .connected:
            Text("\(model.serverType.name ?? model.ip) · via iPhone")
        case .reconnecting:
            if let deadline = model.reconnectDeadline {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    Text("Gives up in \(timeLeft(until: deadline, now: context.date))")
                        .monospacedDigit()
                }
            }
        case .failed, .error:
            EmptyView()     //the message says it all; small watches need the room (the log is on the last page)
        }
    }

    private func timeLeft(until deadline: Date, now: Date) -> String {
        let seconds = max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: settings

private struct SettingsPage: View {
    @ObservedObject var model: ConnectionModel
    @ObservedObject private var workout = WorkoutRecorder.shared
    @State private var showsMagnetometerInfo = false
    @State private var showsWorkoutInfo = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Server")
                    .font(.headline)
                TextField("Automatic", text: $model.ip)        //empty: Connect searches the network
                    .disabled(!model.canEdit)
                TextField("Port", text: $model.port)
                    .disabled(!model.canEdit)
                SearchButton(model: model, thenConnect: false)
                if !model.recentServers.isEmpty {
                    Text("Recent")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    ForEach(model.recentServers) { server in
                        Button(server.port == "6969" ? server.address : "\(server.address):\(server.port)") {
                            model.useRecentServer(server)
                        }
                        .font(.footnote)
                        .disabled(!model.canEdit)
                    }
                }
                Toggle(isOn: $model.useMagnetometer) {
                    Text("Magnetometer")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)        //not broken in two on small watches
                }
                .disabled(!model.canEdit || !model.magnetometerAvailable)
                if !model.magnetometerAvailable {
                    Text("This watch has no magnetometer")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Button {
                    showsMagnetometerInfo = true
                } label: {
                    Label("About the magnetometer", systemImage: "info.circle")
                }
                .font(.footnote)
                Toggle(isOn: $workout.savesWorkouts) {       //can change while tracking: it counts when tracking ends
                    Text("Save workouts")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Button {
                    showsWorkoutInfo = true
                } label: {
                    Label("About workouts", systemImage: "info.circle")
                }
                .font(.footnote)
            }
            .scenePadding(.horizontal)
        }
        .sheet(isPresented: $showsWorkoutInfo) {
            InfoText(title: "Workouts", paragraphs: [
                "While the watch tracks, it records a workout. That keeps it tracking when you lower your wrist.",
                "When you stop, sessions of a minute or longer are saved to Apple Health as Fitness Gaming workouts, with their length. OwOTrack doesn't read or save your heart rate.",
                "Turn off Save workouts to keep tracking with the wrist down without saving anything.",
            ])
        }
        .sheet(isPresented: $showsMagnetometerInfo) {
            InfoText(title: "Magnetometer", paragraphs: [
                "Turning it off can improve latency and battery life, and avoids problems near magnets. The tracker drifts more around the vertical axis then.",
                "With SlimeVR, SlimeVR controls it and this switch follows. Allow it in SlimeVR's settings and in the tracker's settings.",
                "Apple Watch Series 4 has no magnetometer and always tracks without it.",
            ])
        }
    }
}

// MARK: details

private struct DetailsPage: View {
    @ObservedObject var model: ConnectionModel
    @ObservedObject private var workout = WorkoutRecorder.shared
    @State private var health = HKAuthorizationStatus.notDetermined
    @State private var iPhoneReachable = false
    @State private var battery: Float?
    private let refresh = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                stateRow(symbol: "heart.fill", title: "Health", good: health == .sharingAuthorized, bad: health == .sharingDenied, text: healthText)
                stateRow(symbol: "iphone", title: "iPhone", good: iPhoneReachable, bad: false,
                         text: iPhoneReachable ? "Reachable" : "Not reachable right now. Keep it close and OwOTrack open on it")
                if let battery = battery {
                    Label("Battery \(Int((battery * 100).rounded())) %", systemImage: "battery.75")
                        .font(.footnote)
                }
                Text("Log")
                    .font(.headline)
                Text(model.log.isEmpty ? "Nothing logged yet" : model.log)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Text("OwOTrack \(version)")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .scenePadding(.horizontal)
        }
        .onAppear(perform: update)
        .onReceive(refresh) { _ in update() }
    }

    private var healthText: String {
        switch health {
        case .sharingAuthorized:
            return workout.savesWorkouts
                ? "Allowed: tracking keeps running when the screen turns off, and your sessions are saved as workouts"
                : "Allowed: tracking keeps running when the screen turns off. Saving workouts is off in the settings"
        case .sharingDenied:
            return "Not allowed: tracking stops when the screen turns off, and nothing is saved. Allow it on your iPhone: Settings → Privacy & Security → Health → OwOTrack"
        default:
            return "Not asked yet: the watch asks when you connect. It keeps tracking running when the screen turns off, and saves your sessions as workouts"
        }
    }

    private func stateRow(symbol: String, title: String, good: Bool, bad: Bool, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                    .font(.headline)
                Spacer()
                Image(systemName: good ? "checkmark.circle.fill" : (bad ? "xmark.circle.fill" : "exclamationmark.circle.fill"))
                    .foregroundColor(good ? .green : (bad ? .red : .yellow))
            }
            Text(text)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func update() {
        health = HKHealthStore.isHealthDataAvailable() ? HKHealthStore().authorizationStatus(for: HKObjectType.workoutType()) : .notDetermined
        iPhoneReachable = WatchConnectivityTransport.shared.isReachable
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        let level = WKInterfaceDevice.current().batteryLevel
        battery = level < 0 ? nil : level
    }
}

// MARK: workout

//shown once when tracking ends and the session was saved to Health
private struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Label("Workout saved", systemImage: "figure.dance")
                    .font(.headline)
                    .foregroundColor(.green)
                row("clock.fill", summary.durationText, .yellow)
                Text("In Apple Health as Fitness Gaming")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Button("Done") {
                    dismiss()
                }
            }
            .scenePadding(.horizontal)
        }
    }

    private func row(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundColor(color)
                .frame(width: 22)
            Text(text)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

//searches the iPhone's Wi-Fi for SlimeVR: fills in the address, or also connects (after a failed connection)
private struct SearchButton: View {
    @ObservedObject var model: ConnectionModel
    let thenConnect: Bool

    var body: some View {
        Button {
            model.searchPressed(thenConnect: thenConnect)
        } label: {
            Label(model.isSearching ? "Searching…" : "Search network", systemImage: "antenna.radiowaves.left.and.right")
                .frame(maxWidth: .infinity)
        }
        .disabled(!model.canEdit)
    }
}

//an explanation, opened from an "About" button
private struct InfoText: View {
    let title: String
    let paragraphs: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                ForEach(paragraphs, id: \.self) { paragraph in
                    Text(paragraph)
                        .font(.footnote)
                }
            }
        }
    }
}

private extension View {
    //pages scroll vertically from watchOS 10 on, like Apple's apps
    @ViewBuilder
    func pagedVertically() -> some View {
        if #available(watchOS 10.0, *) {
            self.tabViewStyle(.verticalPage)
        } else {
            self.tabViewStyle(.page)
        }
    }

    //the double-tap gesture (watchOS 11, newer watches) presses this button
    @ViewBuilder
    func doubleTapPresses() -> some View {
        if #available(watchOS 11.0, *) {
            self.handGestureShortcut(.primaryAction)
        } else {
            self
        }
    }
}
