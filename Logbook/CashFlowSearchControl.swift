import AppKit
import SwiftUI

struct CashFlowSearchControl: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isExpanded = false
    @State private var showsResults = false
    @State private var text = ""
    @State private var highlightedID: Transaction.ID?

    let library: Library
    let defaultCurrency: LedgerCurrency
    let currencies: [LedgerCurrency]
    let focusRequest: Bool
    let onSelect: (Transaction) -> Void

    var body: some View {
        let search = TransactionNoteSearch(text)
        let results = search.transactions(in: library, currencies: currencies)

        Group {
            if isExpanded {
                TransactionSearchField(text: $text, focusRequest: focusRequest,
                                       onMove: { moveSelection(in: results, by: $0) }, onSubmit: {
                    if let entry = results.first(where: { $0.id == highlightedID }) ?? results.first {
                        select(entry)
                    }
                }, onCancel: closeSearch, onBlur: {
                    if isExpanded && !showsResults { closeSearch() }
                })
                .frame(width: 200)
                .popover(isPresented: resultsPresentation, arrowEdge: .bottom) {
                    resultList(results, search: search)
                }
            } else {
                Button("Search Transactions", systemImage: "magnifyingglass") {
                    isExpanded = true
                }
                .help("Search transaction notes (⌘F)")
            }
        }
        .onChange(of: focusRequest) { isExpanded = true }
        .onChange(of: search.keyword) { _, keyword in
            highlightedID = nil
            showsResults = !keyword.isEmpty
        }
    }

    private var resultsPresentation: Binding<Bool> {
        Binding(get: { showsResults }, set: { isPresented in
            showsResults = isPresented
            if !isPresented { closeSearch() }
        })
    }

    private func resultList(_ results: [Transaction], search: TransactionNoteSearch) -> some View {
        let net = TransactionNoteSearch.netAmount(of: results, in: defaultCurrency)
        let palette = NordFinancePalette(colorScheme: colorScheme)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                if results.count == 1 {
                    Text("1 result")
                } else {
                    Text("\(results.count) results")
                }
                Text("Net \(defaultCurrency.format(net, showPlus: true))")
                    .monospacedDigit()
                    .foregroundStyle(palette.amount(net))
                Spacer(minLength: 8)
                Text("Supported currencies")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(10)
            Divider()
            if results.isEmpty {
                Text("No matching transaction notes.")
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { entry in
                                VStack(spacing: 0) {
                                    Button {
                                        select(entry)
                                    } label: {
                                        resultRow(entry, search: search)
                                    }
                                    .buttonStyle(.plain)
                                    .focusable(false)
                                    .background(highlightedID == entry.id ? Color.accentColor.opacity(0.18) : Color.clear)
                                    .accessibilityAddTraits(highlightedID == entry.id ? .isSelected : [])
                                    if entry.id != results.last?.id { Divider() }
                                }
                                .id(entry.id)
                            }
                        }
                    }
                    .focusable(false)
                    .frame(height: CGFloat(min(results.count, 5)) * 66)
                    .onChange(of: highlightedID) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .frame(width: 460)
        .onExitCommand(perform: closeSearch)
    }

    private func resultRow(_ entry: Transaction, search: TransactionNoteSearch) -> some View {
        let amount = Decimal(entry.minorUnits) * (entry.kind == .expense ? -1 : 1)
        let palette = NordFinancePalette(colorScheme: colorScheme)
        let note = entry.trimmedNote
        var highlightedNote = AttributedString(note)
        if let match = search.match(in: note), let range = Range(match, in: highlightedNote) {
            highlightedNote[range].backgroundColor = Color.accentColor.opacity(0.22)
        }

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(highlightedNote)
                    .fontWeight(.medium)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Text(entry.currency.format(amount, showPlus: true))
                    .monospacedDigit()
                    .foregroundStyle(palette.amount(amount))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Text(resultMetadata(entry))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .font(.callout)
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private func resultMetadata(_ entry: Transaction) -> String {
        var fields = [entry.day.label]
        if entry.postingMonth != entry.day.month {
            fields.append(String(localized: "Posts \(entry.postingMonth.label)"))
        }
        if entry.kind == .income {
            fields.append(String(localized: "Income"))
        } else {
            fields.append(entry.category.isEmpty ? String(localized: "Uncategorized") : entry.category)
            if !entry.paymentMethod.isEmpty { fields.append(entry.paymentMethod) }
        }
        return fields.joined(separator: " · ")
    }

    private func moveSelection(in results: [Transaction], by offset: Int) -> Bool {
        guard !results.isEmpty else { return false }
        let current = results.firstIndex { $0.id == highlightedID }
        let start = offset > 0 ? -1 : results.count
        let index = min(results.count - 1, max(0, (current ?? start) + offset))
        highlightedID = results[index].id
        return true
    }

    private func select(_ entry: Transaction) {
        closeSearch()
        onSelect(entry)
    }

    private func closeSearch() {
        showsResults = false
        isExpanded = false
        text = ""
        highlightedID = nil
    }
}

// The macOS toolbar's field editor handles arrow keys before SwiftUI key handlers.
private struct TransactionSearchField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Bool
    let onMove: (Int) -> Bool
    let onSubmit: () -> Void
    let onCancel: () -> Void
    let onBlur: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> InitialFocusSearchField {
        let field = InitialFocusSearchField()
        field.placeholderString = String(localized: "Search notes")
        field.setAccessibilityLabel(String(localized: "Search transaction notes"))
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: InitialFocusSearchField, context: Context) {
        let shouldFocus = context.coordinator.view.focusRequest != focusRequest
        context.coordinator.view = self
        if field.stringValue != text { field.stringValue = text }
        if shouldFocus { field.requestFocus() }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var view: TransactionSearchField

        init(_ view: TransactionSearchField) { self.view = view }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            view.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            view.onBlur()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveDown(_:)):
                return view.onMove(1)
            case #selector(NSResponder.moveUp(_:)):
                return view.onMove(-1)
            case #selector(NSResponder.insertNewline(_:)):
                view.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                view.onCancel()
                return true
            default:
                return false
            }
        }
    }

    final class InitialFocusSearchField: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            requestFocus()
        }

        func requestFocus() {
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, self.currentEditor() == nil else { return }
                window.makeFirstResponder(self)
            }
        }
    }
}
