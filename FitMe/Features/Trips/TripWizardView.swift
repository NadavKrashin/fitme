import FitEngine
import SwiftData
import SwiftUI

/// Plans a new trip, or edits one: where and when, then what each day holds, then packs.
struct TripWizardView: View {
    @Environment(\.dependencies) private var dependencies
    @Environment(\.dismiss) private var dismiss
    let editing: TripRecord?
    let onPacked: (TripRecord) -> Void
    @State private var model: TripWizardModel?

    var body: some View {
        NavigationStack {
            if let model {
                // The sheet's own dismiss: inside the pushed days step, dismiss would only pop back a step.
                StopsStep(model: model) { trip in
                    dismiss()
                    onPacked(trip)
                }
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil {
                model = dependencies.makeTripWizard(editing: editing)
            }
        }
    }
}

// MARK: Step 1: where and when

private struct StopsStep: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: TripWizardModel
    let onPacked: (TripRecord) -> Void
    @State private var isAddingCity = false
    @State private var showsDays = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                stopsCard
                datesCard
                choiceCard("Laundry on the trip", options: Laundry.allCases, selection: $model.details.laundry) {
                    $0.title
                }
                choiceCard("Luggage", options: Luggage.allCases, selection: $model.details.luggage) { $0.title }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .editorialCanvas()
        .navigationTitle(model.existing == nil ? "New trip" : "Edit trip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if !model.canContinue {
                    Text("Choose a city to continue.")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                }
                Button { showsDays = true } label: {
                    Text("Next: plan your days").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill(.primary))
                // The pill dims itself when disabled; dimmed twice, its label couldn't be read.
                .disabled(!model.canContinue)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 8)
        }
        .sheet(isPresented: $isAddingCity) {
            PlaceSearchView { model.addStop($0) }
        }
        .navigationDestination(isPresented: $showsDays) {
            DaysStep(model: model, onPacked: onPacked)
        }
    }

    private var stopsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where are you going?")
                .font(Theme.title(20))
                .foregroundStyle(Theme.ink)
            ForEach($model.details.stops) { $stop in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.place.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.ink)
                        if !stop.place.detail.isEmpty {
                            Text(stop.place.detail)
                                .font(.caption)
                                .foregroundStyle(Theme.inkMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    Stepper(value: $stop.nights, in: 1 ... TripWizardModel.maxNightsPerStop) {
                        Text(stop.nights == 1 ? "1 night" : "\(stop.nights) nights")
                            .font(.subheadline)
                            .foregroundStyle(Theme.inkMuted)
                            .monospacedDigit()
                    }
                    .fixedSize()
                    Button("Remove \(stop.place.name)", systemImage: "xmark.circle.fill") {
                        if let index = model.details.stops.firstIndex(where: { $0.id == stop.id }) {
                            model.removeStops(at: [index])
                        }
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.inkMuted)
                }
                Divider().overlay(Theme.line)
            }
            Button {
                isAddingCity = true
            } label: {
                Label(model.details.stops.isEmpty ? "Choose a city" : "Add another city", systemImage: "plus")
            }
            .buttonStyle(.pill(model.details.stops.isEmpty ? .accent : .quiet))
        }
        .card()
    }

    private var datesCard: some View {
        let laidOut = model.details.laidOut()
        return VStack(alignment: .leading, spacing: 10) {
            DatePicker("Leaving on", selection: $model.details.startDate, displayedComponents: .date)
                .font(.body)
                .foregroundStyle(Theme.ink)
                .tint(Theme.terracotta)
            if !model.details.stops.isEmpty {
                Text("Home on \(laidOut.endDate.tripDay) · \(laidOut.dayCountText)")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .card()
    }

    private func choiceCard<Option: Hashable>(
        _ title: String,
        options: [Option],
        selection: Binding<Option>,
        label: @escaping (Option) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(Theme.title(17))
                .foregroundStyle(Theme.ink)
            FlowLayout {
                ForEach(options, id: \.self) { option in
                    ChipButton(title: label(option), isOn: selection.wrappedValue == option) {
                        selection.wrappedValue = option
                    }
                }
            }
        }
        .card()
    }
}

// MARK: Step 2: the days

private struct DaysStep: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var model: TripWizardModel
    let onPacked: (TripRecord) -> Void
    @Query private var records: [ItemRecord]
    @State private var isPickingMustPack = false

    var body: some View {
        let recordsByID = Dictionary(uniqueKeysWithValues: records.map { ($0.itemID, $0) })
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("Tap what each day holds. FitMe plans an outfit for each, and packs for all of them.")
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
                weatherStatus
                if !records.isEmpty {
                    MustPackCard(
                        items: model.details.mustPackItemIDs.compactMap { recordsByID[$0]?.item }
                            .sorted { ($0.category.layerOrder, $0.name) < ($1.category.layerOrder, $1.name) },
                        recordsByID: recordsByID
                    ) { isPickingMustPack = true }
                }
                ForEach(model.details.days.indices, id: \.self) { index in
                    DayPlanCard(
                        day: model.details.days[index],
                        number: index + 1,
                        place: model.details.stop(forDay: index)?.place.name ?? "",
                        hints: model.hints(onDay: index)
                    ) { model.toggle($0, onDay: index) }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .editorialCanvas()
        .navigationTitle("Your days")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { packButton }
        .overlay {
            if model.isPacking {
                PackingProgress()
            }
        }
        .task { await model.layOutDays() }
        .sheet(isPresented: $isPickingMustPack) {
            ItemPickerSheet(
                title: "Must-pack pieces",
                note: "Pick the pieces you'll bring whatever the plan says. FitMe packs them, plans days around "
                    + "them, and fills the bag with the rest.",
                items: records.map(\.item).filter(\.category.isStyled),
                recordsByID: recordsByID,
                selection: model.details.mustPackItemIDs,
                confirmTitle: { _ in "Done" },
                onConfirm: { model.details.mustPackItemIDs = $0 }
            )
        }
    }

    @ViewBuilder
    private var weatherStatus: some View {
        switch model.weather {
        case .idle, .loaded:
            EmptyView()
        case .loading:
            HStack(spacing: 10) {
                ProgressView().tint(Theme.terracotta)
                Text("Checking the weather…").font(.subheadline).foregroundStyle(Theme.inkMuted)
            }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(Theme.terracotta)
        }
    }

    private var packButton: some View {
        VStack(spacing: 6) {
            if records.isEmpty {
                Text("Add clothes to your closet first.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
            }
            Button {
                Task {
                    let trip = await model.pack(closet: records.map(\.item), context: modelContext)
                    onPacked(trip)
                }
            } label: {
                Label(model.existing == nil ? "Pack my bag" : "Repack my bag", systemImage: "suitcase")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(.accent))
            .disabled(records.isEmpty || model.isPacking || model.weather == .loading)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 8)
    }
}

private struct DayPlanCard: View {
    @Environment(TemperatureUnitModel.self) private var temperatureUnit
    let day: TripDayPlan
    let number: Int
    let place: String
    /// Calendar events that added occasions to this day.
    let hints: [CalendarHint]
    let onToggle: (Occasion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Day \(number)")
                    .font(Theme.title(18))
                    .foregroundStyle(Theme.ink)
                Text("\(day.date.tripDay) · \(place)")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
                Spacer(minLength: 0)
            }
            Label {
                Text("\(day.weather.summary(in: temperatureUnit.unit)) · \(day.weather.sourceNote)")
            } icon: {
                Image(systemName: day.weather.symbolName).foregroundStyle(Theme.sageInk)
            }
            .font(.footnote)
            .foregroundStyle(Theme.inkMuted)
            if !hints.isEmpty {
                Label {
                    Text(
                        "From your calendar: " + hints.map { "\($0.title) (\($0.occasion.title))" }
                            .joined(separator: ", ")
                    )
                } icon: {
                    Image(systemName: "calendar").foregroundStyle(Theme.terracotta)
                }
                .font(.footnote)
                .foregroundStyle(Theme.ink)
            }
            FlowLayout {
                ForEach(Occasion.allCases, id: \.self) { occasion in
                    ChipButton(
                        title: occasion.title,
                        isOn: day.occasions.contains(occasion),
                        tint: Theme.tint(for: occasion)
                    ) { onToggle(occasion) }
                }
            }
        }
        .card()
    }
}

/// Pieces the user will bring whatever the plan says.
private struct MustPackCard: View {
    let items: [Item]
    let recordsByID: [String: ItemRecord]
    let onChoose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Must-pack pieces")
                .font(Theme.title(18))
                .foregroundStyle(Theme.ink)
            if items.isEmpty {
                Text("Pieces you'll pack whatever the plan says. FitMe packs the rest of the bag around them.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items) { item in
                            ItemThumbnail(item: item, image: recordsByID[item.id]?.cutout, size: 56)
                        }
                    }
                }
            }
            Button(
                items.isEmpty ? "Choose pieces" : "Change",
                systemImage: items.isEmpty ? "plus" : "pencil",
                action: onChoose
            )
            .buttonStyle(.pill(.quiet))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct PackingProgress: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large).tint(Theme.terracotta)
            Text("Choosing the fewest pieces that dress every day…")
                .font(.callout)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .shadow(color: Theme.shadow, radius: 20, y: 8)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas.opacity(0.6))
    }
}

// MARK: City search

#if DEBUG
#Preview {
    TripWizardView(editing: nil) { _ in }
        .environment(\.dependencies, .preview())
        .environment(PreviewData.temperatureUnit)
        .modelContainer(PreviewData.container)
}
#endif
