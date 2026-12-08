import Charts
import SwiftUI

struct CashFlowView: View {
    @Environment(LogbookStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var currency: LedgerCurrency
    @State var month: MonthKey
    @Binding var metric: CashFlowMetric
    @State private var draft: Transaction?
    @State private var searchFocusRequest = false
    @State private var pendingSearchResult: Transaction?
    @State private var deletion: Transaction?
    @State private var error: String?
    @State private var showsExpenseBreakdown = false
    @State private var expenseBreakdownPeriod = CashFlowExpensePeriod.selectedMonth

    var body: some View {
        let current = store.preferences.today.month
        let report = CashFlowReport(library: store.library, currency: currency)
        let history = report.history(through: current)
        let selected = min(max(month, history.lowerBound), history.upperBound)
        let monthSelection = Binding(get: { selected }, set: { month = $0 })
        let summary = report.month(selected)
        let average = report.average(before: selected, current: current, period: store.preferences.cashFlowAveragePeriod)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        metricMenu
                        Spacer(minLength: 12)
                        CurrencySelection(currency: $currency)
                            .labelsHidden()
                            .fixedSize()
                    }
                    Divider()
                    CashFlowChart(currency: currency, report: report, metric: metric,
                                  history: history, month: monthSelection)
                        .id(currency)
                    Divider()
                    transactions(summary, average: average, month: monthSelection, history: history)
                }
                .padding(20)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .task(id: pendingSearchResult?.id) {
                guard let entry = pendingSearchResult else { return }
                proxy.scrollTo(entry.id, anchor: .center)
                await Task.yield()
                guard !Task.isCancelled, pendingSearchResult?.id == entry.id else { return }
                pendingSearchResult = nil
                if store.preferences.selectableCurrencies.contains(entry.currency) { draft = entry }
            }
        }
        .accessibilityHidden(showsExpenseBreakdown)
        .overlay(alignment: .trailing) {
            ZStack(alignment: .trailing) {
                if showsExpenseBreakdown {
                    let estimates = store.preferences.includesEstimatedSpending
                        ? report.estimatedSpending(from: BalanceReport(library: store.library, currency: currency),
                                                   through: current)
                        : [:]
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { showsExpenseBreakdown = false }
                        .accessibilityHidden(true)
                        .transition(.identity)

                    CashFlowExpenseBreakdown(period: $expenseBreakdownPeriod, report: report,
                                             selected: selected, current: current, currency: currency,
                                             estimatedSpending: estimates)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.16), radius: 10, x: -3)
                        .transition(.move(edge: .trailing))
                        .zIndex(1)
                }
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showsExpenseBreakdown)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if metric == .expense {
                    Button("Spending Breakdown", systemImage: "chart.pie") {
                        showsExpenseBreakdown.toggle()
                    }
                    .help("Spending Breakdown")
                }
                CashFlowSearchControl(library: store.library, defaultCurrency: store.preferences.defaultCurrency,
                                      currencies: store.preferences.selectableCurrencies,
                                      focusRequest: searchFocusRequest, onSelect: revealSearchResult)
                Button("New Transaction", systemImage: "plus") {
                    let today = store.preferences.today
                    let day = today.month == selected ? today : DayKey(selected.date)
                    draft = Transaction(day: day, kind: metric.transactionKind ?? .expense, currency: currency)
                }
            }
        }
        .onExitCommand(perform: showsExpenseBreakdown ? { showsExpenseBreakdown = false } : nil)
        .focusedSceneValue(\.cashFlowSearchAction) { searchFocusRequest.toggle() }
        .onChange(of: history) { month = selected }
        .onChange(of: metric) { showsExpenseBreakdown = false }
        .sheet(item: $draft) { entry in
            TransactionEditor(entry: entry) { saved in
                try store.save([.transaction(saved)])
                currency = saved.currency
                month = saved.postingMonth
            }
        }
        .confirmationDialog("Delete this transaction?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { entry in
            Button("Delete Transaction", role: .destructive) {
                do { try store.save(removing: [Record.transaction(entry).key]) }
                catch { self.error = error.localizedDescription }
            }
        }
        .logbookError($error)
    }

    private func revealSearchResult(_ entry: Transaction) {
        guard store.preferences.selectableCurrencies.contains(entry.currency) else { return }
        currency = entry.currency
        month = entry.postingMonth
        metric = metric.including(entry.kind)
        pendingSearchResult = entry
    }

    private var palette: NordFinancePalette {
        NordFinancePalette(colorScheme: colorScheme)
    }

    private var metricMenu: some View {
        Menu {
            Picker("Cash Flow View", selection: $metric) {
                ForEach(CashFlowMetric.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(metric.title).font(.largeTitle.bold()).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .accessibilityLabel("Cash Flow View")
        .accessibilityValue(Text(metric.title))
        .accessibilityAddTraits(.isHeader)
    }

    private func transactions(_ summary: CashFlowMonth, average: CashFlowMonthlyAverage?, month: Binding<MonthKey>,
                              history: ClosedRange<MonthKey>) -> some View {
        let entries = metric.entries(in: summary)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Transactions")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                MonthNavigation(title: "Transaction month", month: month, bounds: history)
            }
            monthlyTotals(summary, average: average)
            averageRange(average)
            if entries.isEmpty {
                Text("No transactions to show for this month.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        VStack(spacing: 0) {
                            Divider()
                            transactionRow(entry)
                        }
                        .id(entry.id)
                    }
                }
            }
        }
    }

    private func monthlyTotals(_ summary: CashFlowMonth, average: CashFlowMonthlyAverage?) -> some View {
        let totals = metric == .netIncome ? CashFlowMetric.allCases : [metric]
        return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            GridRow {
                ForEach(totals, id: \.self) { item in
                    Text(item.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            GridRow(alignment: .firstTextBaseline) {
                ForEach(totals, id: \.self) { item in
                    let amount = item.amount(in: summary)
                    let formatted = currency.format(amount)
                    Text(formatted)
                        .font((item == metric ? Font.title2 : .body).weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.amount(amount))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityLabel("\(Text(item.title)) \(formatted)")
                }
            }
            GridRow(alignment: .top) {
                ForEach(totals, id: \.self) { item in
                    CashFlowAverageBar(metric: item, amount: item.amount(in: summary),
                                       average: average.map { item.amount(in: $0) }, currency: currency)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func averageRange(_ average: CashFlowMonthlyAverage?) -> some View {
        HStack(spacing: 12) {
            Group {
                if let months = average?.months {
                    Text("Based on \(monthRangeLabel(months))")
                } else {
                    Text("No completed months to average")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Picker("Monthly average period", selection: averagePeriodSelection) {
                ForEach(CashFlowAveragePeriod.allCases, id: \.self) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }

    private var averagePeriodSelection: Binding<CashFlowAveragePeriod> {
        Binding {
            store.preferences.cashFlowAveragePeriod
        } set: { period in
            var preferences = store.preferences
            preferences.cashFlowAveragePeriod = period
            do { try store.save(preferences: preferences) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func transactionRow(_ entry: Transaction) -> some View {
        let amount = (entry.kind == .expense ? -1 : 1) * Decimal(entry.minorUnits)
        let note = entry.trimmedNote
        return Button {
            draft = entry
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if note.isEmpty {
                        Text("No note").foregroundStyle(.secondary)
                    } else {
                        Text(note).fontWeight(.medium)
                    }
                    Spacer(minLength: 0)
                    Text(currency.format(amount, showPlus: true))
                        .monospacedDigit()
                        .foregroundStyle(palette.amount(amount))
                        .minimumScaleFactor(0.65)
                        .layoutPriority(1)
                }
                .font(.callout)
                .lineLimit(1)
                HStack(spacing: 4) {
                    Text(entry.day.label).layoutPriority(1)
                    Text("·")
                    if entry.kind == .expense {
                        if entry.category.isEmpty {
                            Text("Uncategorized")
                        } else {
                            Text(entry.category)
                        }
                        if !entry.paymentMethod.isEmpty {
                            Text("·")
                            Text(entry.paymentMethod)
                        }
                    } else {
                        Text("Income")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete Transaction", role: .destructive) { deletion = entry }
        }
    }

}

private func monthRangeLabel(_ months: ClosedRange<MonthKey>) -> String {
    let start = months.lowerBound.label
    return months.lowerBound == months.upperBound ? start : "\(start) – \(months.upperBound.label)"
}

private struct CashFlowExpenseBreakdown: View {
    @Binding var period: CashFlowExpensePeriod
    @State private var hoveredSlice: Int?
    let report: CashFlowReport
    let selected: MonthKey
    let current: MonthKey
    let currency: LedgerCurrency
    let estimatedSpending: [MonthKey: Decimal]

    private static let sliceColors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal]
    private static let innerRadius = 0.70

    var body: some View {
        let months = report.expenseBreakdownMonths(for: period, selected: selected, current: current,
                                                  estimatedSpending: estimatedSpending)
        let categories = months.map { report.expenseBreakdown(in: $0, estimatedSpending: estimatedSpending) } ?? []
        return VStack(alignment: .leading, spacing: 12) {
            Text("Spending Breakdown")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack {
                if let months {
                    Text(monthRangeLabel(months))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Picker("Spending breakdown period", selection: $period) {
                    ForEach(CashFlowExpensePeriod.allCases, id: \.self) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            Divider()
            if let months, !categories.isEmpty {
                let summary = CashFlowExpenseSummary(categories: categories, months: months)
                let individual = summary.individualCategories
                spendingChart(summary, individual: individual)
                Divider()
                ScrollView {
                    VStack(spacing: 14) {
                        categoryRows(categories, individual: individual)
                        monthlyAverageFooter(summary)
                    }
                    .padding(.trailing, 8)
                }
            } else {
                Text("No expenses in this period.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .frame(width: 286)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .onChange(of: months) { hoveredSlice = nil }
        .onChange(of: currency) { hoveredSlice = nil }
    }

    private func spendingChart(_ summary: CashFlowExpenseSummary, individual: [CashFlowExpenseShare]) -> some View {
        let total = summary.total
        let other = summary.other
        let amounts = individual.map(\.amount) + (other > 0 ? [other] : [])
        var boundary = 0.0
        let angles = amounts.map { amount in
            let start = boundary
            boundary += NSDecimalNumber(decimal: amount).doubleValue
            return start..<boundary
        }
        let activeSlice = hoveredSlice.flatMap { angles.indices.contains($0) ? $0 : nil }
        return Chart {
            ForEach(angles.indices, id: \.self) { index in
                let color = sliceColor(index, visibleCount: individual.count)
                let share = NSDecimalNumber(decimal: amounts[index] / total).doubleValue
                let inset = angles.count > 1 ? min(1, share * 100) : 0
                SectorMark(angle: .value("Spending", angles[index]),
                           innerRadius: .ratio(Self.innerRadius), angularInset: inset)
                    .foregroundStyle(color.opacity(activeSlice == nil || activeSlice == index ? 1 : 0.38))
                    .accessibilityLabel(sliceName(index, individual: individual))
                    .accessibilityValue(currency.format(amounts[index]))
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let point) = phase else {
                                hoveredSlice = nil
                                return
                            }
                            let radius = min(plot.width, plot.height) / 2
                            let distance = hypot(point.x - plot.midX, point.y - plot.midY)
                            guard distance >= radius * Self.innerRadius, distance <= radius else {
                                hoveredSlice = nil
                                return
                            }
                            let position = CGPoint(x: point.x - plot.minX, y: point.y - plot.minY)
                            let value = proxy.value(atAngle: proxy.angle(at: position), as: Double.self)
                            hoveredSlice = value.flatMap { angle in angles.firstIndex { $0.contains(angle) } }
                        }
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(width: 210, height: 210)
        .overlay {
            VStack(spacing: 2) {
                (activeSlice.map { sliceName($0, individual: individual) }
                    ?? Text("Total Spending"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(currency.format(activeSlice.map { amounts[$0] } ?? total))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text(activeSlice.map { amounts[$0] / total } ?? Decimal.zero,
                     format: .percent.precision(.fractionLength(0...1)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .opacity(activeSlice == nil ? 0 : 1)
                    .accessibilityHidden(activeSlice == nil)
            }
            .frame(width: 134)
            .accessibilityElement(children: .combine)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
    }

    private func sliceName(_ index: Int, individual: [CashFlowExpenseShare]) -> Text {
        index < individual.count ? categoryName(individual[index]) : Text("Other")
    }

    private func categoryRows(_ categories: [CashFlowExpenseShare], individual: [CashFlowExpenseShare]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 7) {
            ForEach(categories, id: \.category) { item in
                let index = individual.firstIndex { $0.category == item.category } ?? individual.count
                GridRow {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(sliceColor(index, visibleCount: individual.count))
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        categoryName(item)
                            .lineLimit(1)
                            .help(categoryName(item))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(currency.rawValue)
                        .gridColumnAlignment(.leading)
                        .accessibilityHidden(true)
                    Text(currency.formattedNumber(item.amount))
                        .gridColumnAlignment(.trailing)
                        .accessibilityLabel(currency.format(item.amount))
                    Text(item.share, format: .percent.precision(.fractionLength(0...1)))
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.callout.monospacedDigit())
    }

    private func monthlyAverageFooter(_ summary: CashFlowExpenseSummary) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack {
                Text("Total spending")
                Spacer()
                Text(currency.format(summary.total))
            }
            (summary.monthCount == 1 ? Text("÷ 1 month") : Text("÷ \(summary.monthCount) months"))
                .foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("Monthly average")
                Spacer()
                Text(currency.format(summary.monthlyAverage))
            }
            .fontWeight(.semibold)
        }
        .font(.callout.monospacedDigit())
    }

    private func categoryName(_ item: CashFlowExpenseShare) -> Text {
        guard let category = item.category else { return Text("Estimated spending").italic() }
        return category.isEmpty ? Text("No category assigned").italic() : Text(category)
    }

    private func sliceColor(_ index: Int, visibleCount: Int) -> Color {
        guard index < visibleCount else { return .secondary }
        if visibleCount <= Self.sliceColors.count { return Self.sliceColors[index] }
        return Color(hue: Double(index) / Double(visibleCount), saturation: 0.65, brightness: 0.82)
    }
}

private extension CashFlowExpensePeriod {
    var title: LocalizedStringKey {
        if self == .selectedMonth { return "Selected Month" }
        if self == .allHistory { return "All History" }
        return "Last \(rawValue) months"
    }
}

private struct CashFlowAverageBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let metric: CashFlowMetric
    let amount: Decimal
    let average: Decimal?
    let currency: LedgerCurrency

    var body: some View {
        let palette = NordFinancePalette(colorScheme: colorScheme)
        let progress = CashFlowAverageProgress(metric: metric, amount: amount, average: average)
        let signed = metric == .netIncome
        let fillStart = min(progress.zero, progress.fillEnd)
        let fillWidth = abs(progress.fillEnd - progress.zero)
        let fillColor = signed ? palette.amount(amount) : palette.comparisonAccent
        let percentColor = signed && progress.ratio != nil ? palette.amount(amount) : .secondary
        let averageValue = average.map { currency.format($0) } ?? "—"
        let format = Decimal.FormatStyle.Percent().precision(.fractionLength(0...1))
        let percent = progress.ratio.map {
            $0.formatted(signed ? format.sign(strategy: .always(includingZero: false)) : format)
        } ?? "—"
        let difference = average.map { currency.format(amount - $0, showPlus: true) } ?? "—"
        return VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.track).frame(height: 6)
                    if fillWidth > 0 {
                        Capsule().fill(fillColor)
                            .frame(width: geometry.size.width * fillWidth, height: 6)
                            .offset(x: geometry.size.width * fillStart)
                    }
                    if signed {
                        Rectangle().fill(palette.comparisonZero)
                            .frame(width: 1, height: 6)
                            .position(x: geometry.size.width * progress.zero, y: geometry.size.height / 2)
                    }
                    if let marker = progress.averageMarker {
                        Rectangle().fill(palette.comparisonAccent)
                            .frame(width: 1, height: 10)
                            .position(x: geometry.size.width * marker, y: geometry.size.height / 2)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text("Avg. \(averageValue)").fixedSize()
                    Spacer(minLength: 0)
                    Text(percent).foregroundStyle(percentColor).fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Avg. \(averageValue)").lineLimit(1).minimumScaleFactor(0.7)
                    Text(percent).foregroundStyle(percentColor)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Text(metric.title)). Monthly average \(averageValue). Percentage of average \(percent). Difference from average \(difference).")
        .help("Difference from monthly average \(difference)")
    }
}

private extension CashFlowAveragePeriod {
    var title: LocalizedStringKey {
        if self == .allHistory { return "All History" }
        return "Last \(rawValue) months"
    }
}

extension CashFlowMetric {
    var title: LocalizedStringKey {
        switch self {
        case .netIncome: "Net Income"
        case .income: "Income"
        case .expense: "Expense"
        }
    }
}

private struct TransactionEditor: View {
    @Environment(LogbookStore.self) private var store
    @State private var entry: Transaction
    @State private var amount: String
    let save: (Transaction) throws -> Void

    init(entry: Transaction, save: @escaping (Transaction) throws -> Void) {
        _entry = State(initialValue: entry)
        _amount = State(initialValue: entry.minorUnits == 0 ? "" : entry.currency.plain(entry.minorUnits))
        self.save = save
    }

    var body: some View {
        let exists = store.library.transactions.contains { $0.id == entry.id }
        Editor(title: exists ? "Edit Transaction" : "New Transaction", save: saveEntry) {
            LabeledContent("Direction") {
                Picker("Direction", selection: $entry.kind) {
                    ForEach(TransactionKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }
            LogbookDatePicker(title: "Transaction date", day: $entry.day, todayShortcut: store.preferences.today)
            CurrencySelection(currency: $entry.currency)
            TextField("Amount (\(entry.currency.rawValue))", text: $amount)
            TextField("Note", text: $entry.note, axis: .vertical)
                .lineLimit(1...5)
            if entry.kind == .expense {
                TextField("Category (optional)", text: $entry.category)
                TextField("Payment method (optional)", text: $entry.paymentMethod)
                HStack {
                    Spacer(minLength: 0)
                    Toggle("Settle next month", isOn: $entry.settlesNextMonth)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                }
            }
        }
    }

    private func saveEntry() throws {
        guard store.preferences.selectableCurrencies.contains(entry.currency) else {
            throw LogbookError.message("Choose a supported currency in Bookkeeping settings.")
        }
        try entry.validateNote()
        guard let minorUnits = entry.currency.parse(amount), minorUnits > 0 else {
            throw LogbookError.message("Enter a positive amount in \(entry.currency.rawValue) with up to \(entry.currency.fractionDigits) decimal places.")
        }
        guard entry.postingMonth.index <= 119_999 else {
            throw LogbookError.message("Choose a date with a posting month before year 10000.")
        }
        var saved = entry
        saved.note = entry.trimmedNote
        saved.minorUnits = minorUnits
        saved.paymentMethod = saved.kind == .expense
            ? saved.paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        saved.settlesNextMonth = saved.kind == .expense && saved.settlesNextMonth
        saved.category = saved.kind == .expense
            ? saved.category.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        try save(saved)
    }
}
