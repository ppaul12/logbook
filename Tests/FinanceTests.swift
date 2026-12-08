import Foundation
import Testing
@testable import LogbookCore

@Test func supportedCurrenciesUsePlaceholdersUntilConfigured() throws {
    let legacy = Data(#"{"defaultCurrency":"USD","timeZoneID":"Asia/Tokyo","weekStart":2}"#.utf8)
    var preferences = try JSONDecoder().decode(Preferences.self, from: legacy)
    #expect(preferences.supportedCurrencyInput.isEmpty)
    #expect(preferences.selectableCurrencies == [.cny, .jpy])
    #expect(preferences.defaultCurrency == .jpy)

    preferences.setSupportedCurrencies(from: " CNY, jpy, GBP, ZZZ, 123, jpy, JP, ")
    #expect(preferences.selectableCurrencies.map(\.rawValue) == ["CNY", "JPY", "GBP"])
    #expect(preferences.supportedCurrencyInput == "CNY, JPY, GBP")
    #expect(preferences.defaultCurrency == .jpy)

    preferences.setSupportedCurrencies(from: "GBP, CNY")
    #expect(preferences.defaultCurrency.rawValue == "GBP")
    #expect(preferences.currency(for: .jpy).rawValue == "GBP")
    #expect(preferences.currency(for: .cny) == .cny)
    let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences))
    #expect(restored == preferences)

    preferences.setSupportedCurrencies(from: " ")
    #expect(preferences.supportedCurrencyInput.isEmpty)
    #expect(preferences.selectableCurrencies == [.cny, .jpy])
    #expect(preferences.defaultCurrency == .jpy)
}

@MainActor
@Test func changingSupportedCurrenciesHidesRecordsWithoutDeletingThem() throws {
    let store = try LogbookStore(inMemory: true)
    let day = try #require(DayKey(rawValue: "2026-11-19"))
    let account = Account(name: "Yen savings", currency: .jpy, opened: day.month)
    let snapshot = Balance(accountID: account.id, month: day.month, minorUnits: 2500)
    let entry = Transaction(day: day, minorUnits: 100, currency: .jpy, note: "Lunch")
    let records: [Record] = [.account(account), .balance(snapshot), .transaction(entry)]
    try store.save(records)

    var preferences = store.preferences
    preferences.setSupportedCurrencies(from: "CNY")
    try store.save(preferences: preferences)
    let search = TransactionNoteSearch("Lunch")
    #expect(search.transactions(in: store.library, currencies: store.preferences.selectableCurrencies).isEmpty)
    #expect(store.library.records == Library(records).records)

    preferences.setSupportedCurrencies(from: "CNY, JPY")
    try store.save(preferences: preferences)
    #expect(search.transactions(in: store.library, currencies: store.preferences.selectableCurrencies) == [entry])
    #expect(BalanceReport(library: store.library, currency: .jpy).month(day.month).total == 2500)
}

@Test func olderPreferencesDefaultToTwelveMonthsForCashFlowAverages() throws {
    let old = Data("""
        {"defaultCurrency":"JPY","timeZoneID":"Asia/Tokyo","weekStart":2}
        """.utf8)
    let preferences = try JSONDecoder().decode(Preferences.self, from: old)
    let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences)) as? [String: Any])
    #expect(encoded["cashFlowAveragePeriod"] as? Int == 12)
    #expect(!preferences.includesEstimatedSpending)
    var optedIn = preferences
    optedIn.includesEstimatedSpending = true
    #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(optedIn)).includesEstimatedSpending)
}

@MainActor
@Test func savingTransactionsRejectsBlankNotes() throws {
    let store = try LogbookStore(inMemory: true)
    let day = try #require(DayKey(rawValue: "2026-11-19"))
    let blank = Transaction(day: day, minorUnits: 100, currency: .jpy, note: " \n\t")
    #expect(throws: LogbookError.self) { try store.save([.transaction(blank)]) }
    #expect(store.library.transactions.isEmpty)

    var expense = blank
    expense.note = "Lunch\nwith a friend"
    try store.save([.transaction(expense)])
    var edited = expense
    edited.note = ""
    #expect(throws: LogbookError.self) { try store.save([.transaction(edited)]) }
    #expect(store.library.transactions.first?.note == "Lunch\nwith a friend")
}

@Test func onlyExpensesMarkedForNextMonthRollIntoJanuary() throws {
    let day = try #require(DayKey(rawValue: "2026-12-31"))
    var expense = Transaction(day: day, kind: .expense, minorUnits: 1200, currency: .jpy,
                              paymentMethod: "Store card", settlesNextMonth: true)
    #expect(expense.postingMonth.rawValue == "2027-01")
    expense.paymentMethod = "Credit card"
    expense.settlesNextMonth = false
    #expect(expense.postingMonth == day.month)
    expense.settlesNextMonth = true
    expense.kind = .income
    #expect(expense.postingMonth == day.month)
    expense.kind = .expense
    expense.day = day.adding(days: 1)
    #expect(expense.postingMonth.rawValue == "2027-02")
}

@Test func storedTransactionsRetainLegacyPostingMonths() throws {
    let decoder = JSONDecoder()
    let expense = try decoder.decode(Transaction.self, from: Data("""
        {"id":"expense","day":"2026-12-31","kind":"expense","minorUnits":100,"currency":"JPY",
         "paymentMethod":"credit_card","note":""}
        """.utf8))
    let income = try decoder.decode(Transaction.self, from: Data("""
        {"id":"income","day":"2026-12-31","kind":"income","minorUnits":100,"currency":"JPY",
         "paymentMethod":"bank_transfer","note":""}
        """.utf8))
    #expect(expense.paymentMethod == "Credit card")
    #expect(expense.category.isEmpty)
    #expect(expense.settlesNextMonth)
    #expect(expense.postingMonth.rawValue == "2027-01")
    #expect(income.paymentMethod.isEmpty)
    #expect(!income.settlesNextMonth)
    #expect(income.postingMonth == income.day.month)

    var edited = expense
    edited.paymentMethod = "credit_card"
    edited.settlesNextMonth = false
    #expect(try decoder.decode(Transaction.self, from: JSONEncoder().encode(edited)) == edited)
}

@MainActor
@Test func legacyExpenseCategoriesBecomeIndependentTextWhenTheStoreReopens() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Logbook.store")
    let day = try #require(DayKey(rawValue: "2026-11-19"))
    let category = ExpenseCategory(id: "dining", name: "Eating out")
    let first = Transaction(day: day, minorUnits: 100, currency: .jpy, note: "Lunch", categoryID: category.id)
    let second = Transaction(day: day.adding(days: 2), minorUnits: 20, currency: .cny,
                             note: "Dinner", categoryID: category.id)
    let uncategorized = Transaction(day: day, minorUnits: 40, currency: .jpy, note: "Snacks")

    do {
        let store = try LogbookStore(url: url)
        try store.save([.transaction(first), .transaction(second), .expenseCategory(category), .transaction(uncategorized)])
    }
    do {
        let store = try LogbookStore(url: url)
        var edited = try #require(store.library.transactions.first { $0.id == first.id })
        #expect(edited.category == "Eating out")
        #expect(edited.categoryID == nil)
        edited.category = "Lunch"
        try store.save([.transaction(edited)])
    }
    let store = try LogbookStore(url: url)
    let categories = Dictionary(uniqueKeysWithValues: store.library.transactions.map { ($0.id, $0.category) })
    #expect(categories == [first.id: "Lunch", second.id: "Eating out", uncategorized.id: ""])
}

@Test func currencyIsolationAndMinorUnits() throws {
    let day = try #require(DayKey(rawValue: "2026-11-19"))
    #expect(LedgerCurrency.jpy.parse("12.50") == nil)
    #expect(LedgerCurrency.cny.parse("12.50") == 1250)
    #expect(LedgerCurrency.cny.parse("12.501") == nil)
    #expect(LedgerCurrency.cny.parse("-92233720368547758.08") == Int64.min)
    let yen = Transaction(day: day, kind: .income, minorUnits: 12, currency: .jpy)
    let yuan = Transaction(day: day, minorUnits: 1250, currency: .cny)
    let yenAccount = Account(name: "JPY", currency: .jpy, opened: day.month)
    let yuanAccount = Account(name: "CNY", currency: .cny, opened: day.month)
    let library = Library([
        .transaction(yen), .transaction(yuan), .account(yenAccount), .account(yuanAccount),
        .balance(Balance(accountID: yenAccount.id, month: day.month, minorUnits: 50)),
        .balance(Balance(accountID: yuanAccount.id, month: day.month, minorUnits: 123))
    ])
    #expect(CashFlowReport(library: library, currency: .jpy).month(day.month).net == 12)
    #expect(CashFlowReport(library: library, currency: .cny).month(day.month).net == -1250)
    #expect(BalanceReport(library: library, currency: .jpy).month(day.month).total == 50)
    #expect(BalanceReport(library: library, currency: .cny).month(day.month).total == 123)
}

@Test func cashFlowMetricsKeepExpenseBarsNegativeAndFilterMonthlyTransactions() throws {
    let day = try #require(DayKey(rawValue: "2026-11-19"))
    let income = Transaction(day: day, kind: .income, minorUnits: 80, currency: .jpy)
    let expense = Transaction(day: day, minorUnits: 120, currency: .jpy)
    let month = CashFlowMonth(entries: [income, expense])

    #expect(CashFlowMetric.netIncome.amount(in: month) == -40)
    #expect(CashFlowMetric.income.amount(in: month) == 80)
    #expect(CashFlowMetric.expense.amount(in: month) == -120)
    #expect(CashFlowMetric.netIncome.entries(in: month) == [income, expense])
    #expect(CashFlowMetric.income.entries(in: month) == [income])
    #expect(CashFlowMetric.expense.entries(in: month) == [expense])
}

@Test func cashFlowSearchMatchesNotesAcrossTheLedgerInTransactionDateOrder() throws {
    let firstDay = try #require(DayKey(rawValue: "2025-12-31"))
    let secondDay = try #require(DayKey(rawValue: "2026-01-01"))
    let expense = Transaction(day: firstDay, currency: .jpy, settlesNextMonth: true, note: "Amazon Prime")
    let income = Transaction(day: secondDay, kind: .income, currency: .cny, note: "Refund from AMAZON")
    let unrelated = Transaction(day: secondDay, currency: .cny, paymentMethod: "Amazon Pay",
                                note: "Lunch", category: "Amazon")
    let library = Library([.transaction(expense), .transaction(unrelated), .transaction(income)])

    let search = TransactionNoteSearch("  amazon\n")
    #expect(search.transactions(in: library) == [income, expense])
    let range = try #require(search.match(in: income.note))
    #expect(income.note[range] == "AMAZON")
    #expect(TransactionNoteSearch(" \n\t").transactions(in: library).isEmpty)
}

@Test func cashFlowSearchRevealsSelectedExpenseInItsPostingMonth() throws {
    let transactionDay = try #require(DayKey(rawValue: "2026-12-31"))
    let postingMonth = try #require(MonthKey(rawValue: "2027-01"))
    let entry = Transaction(day: transactionDay, currency: .cny, settlesNextMonth: true, note: "Credit card purchase")
    let report = CashFlowReport(library: Library([.transaction(entry)]), currency: entry.currency)

    let metric = CashFlowMetric.income.including(entry.kind)
    #expect(metric == .expense)
    #expect(metric.entries(in: report.month(postingMonth)) == [entry])
    #expect(CashFlowMetric.expense.including(.income) == .income)
    #expect(CashFlowMetric.netIncome.including(entry.kind) == .netIncome)
}

@Test func cashFlowSearchNetTotalsOnlyMatchingTransactionsInTheRequestedCurrency() throws {
    let day = try #require(DayKey(rawValue: "2026-01-01"))
    let library = Library([
        .transaction(Transaction(day: day, kind: .income, minorUnits: 700, currency: .jpy, note: "Amazon refund")),
        .transaction(Transaction(day: day, minorUnits: 900, currency: .jpy, note: "Amazon purchase")),
        .transaction(Transaction(day: day, minorUnits: 500, currency: .cny, note: "Amazon purchase")),
        .transaction(Transaction(day: day, minorUnits: 300, currency: .jpy, note: "Lunch"))
    ])

    let matches = TransactionNoteSearch("Amazon").transactions(in: library)
    #expect(TransactionNoteSearch.netAmount(of: matches, in: .jpy) == -200)
    #expect(TransactionNoteSearch.netAmount(of: matches, in: .cny) == -500)
    let otherCurrency = try #require(LedgerCurrency(rawValue: "USD"))
    #expect(TransactionNoteSearch.netAmount(of: matches, in: otherCurrency) == 0)
}

@Test func cashFlowMonthSelectionCoversCurrentMonthAndPostingHistoryForItsCurrency() throws {
    let day = try #require(DayKey(rawValue: "2026-11-19"))
    let prior = try #require(DayKey(rawValue: "2026-07-02"))
    let unrelated = try #require(DayKey(rawValue: "2025-01-01"))
    let library = Library([
        .transaction(Transaction(day: prior, minorUnits: 120, currency: .jpy)),
        .transaction(Transaction(day: day, minorUnits: 100, currency: .jpy, settlesNextMonth: true)),
        .transaction(Transaction(day: unrelated, minorUnits: 20, currency: .cny))
    ])
    let report = CashFlowReport(library: library, currency: .jpy)
    #expect(report.history(through: day.month) == prior.month...day.month.adding(months: 1))
    #expect(CashFlowReport(library: Library(), currency: .jpy).history(through: day.month) == day.month...day.month)
}

@Test func cashFlowAveragesUseCompleteMonthsBeforeSelectionAndCountGapsAsZero() throws {
    let january = try #require(DayKey(rawValue: "2025-01-01"))
    let june = try #require(DayKey(rawValue: "2026-06-01"))
    let august = try #require(DayKey(rawValue: "2026-08-01"))
    let september = try #require(DayKey(rawValue: "2026-09-30"))
    let october = try #require(DayKey(rawValue: "2026-10-01"))
    let november = try #require(DayKey(rawValue: "2026-11-19"))
    let december = november.month.adding(months: 1)
    let library = Library([
        .transaction(Transaction(day: january, kind: .income, minorUnits: 1950, currency: .jpy)),
        .transaction(Transaction(day: june, kind: .income, minorUnits: 100, currency: .jpy)),
        .transaction(Transaction(day: august, kind: .income, minorUnits: 90, currency: .jpy)),
        .transaction(Transaction(day: september, minorUnits: 30, currency: .jpy, settlesNextMonth: true)),
        .transaction(Transaction(day: october, kind: .income, minorUnits: 60, currency: .jpy)),
        .transaction(Transaction(day: november, kind: .income, minorUnits: 5000, currency: .jpy)),
        .transaction(Transaction(day: november, minorUnits: 7000, currency: .jpy, settlesNextMonth: true)),
        .transaction(Transaction(day: september, kind: .income, minorUnits: 400, currency: .cny))
    ])
    let report = CashFlowReport(library: library, currency: .jpy)
    let average = try #require(report.average(before: november.month, current: november.month, period: .threeMonths))
    #expect(average.months == august.month...october.month)
    #expect(average.income == 50)
    #expect(average.expenses == 10)
    #expect(average.net == 40)

    let historical = try #require(report.average(before: september.month, current: november.month, period: .threeMonths))
    #expect(historical.months == june.month...august.month)
    #expect(historical.expenses == 0)

    let future = try #require(report.average(before: december, current: november.month, period: .threeMonths))
    #expect(future.months == average.months)
    #expect(future.income == 50)
    #expect(future.expenses == 10)

    let all = try #require(report.average(before: november.month, current: november.month, period: .allHistory))
    #expect(all.months == january.month...october.month)
    #expect(all.income == 100)

    let yuan = CashFlowReport(library: library, currency: .cny)
    let short = try #require(yuan.average(before: november.month, current: november.month, period: .twelveMonths))
    #expect(short.months == september.month...october.month)
    #expect(short.income == 200)
    #expect(short.expenses == 0)
    #expect(yuan.average(before: september.month, current: november.month, period: .allHistory) == nil)
}

@Test func cashFlowExpensePeriodsEndAtTheSelectedMonth() throws {
    let selected = try #require(MonthKey(rawValue: "2027-01"))
    let expected: [(CashFlowExpensePeriod, String)] = [
        (.selectedMonth, "2027-01"),
        (.threeMonths, "2026-11"),
        (.sixMonths, "2026-08"),
        (.twelveMonths, "2026-02"),
        (.twentyFourMonths, "2025-02")
    ]

    let report = CashFlowReport(library: Library(), currency: .jpy)
    #expect(CashFlowExpensePeriod.allCases == expected.map(\.0) + [.allHistory])
    for (period, start) in expected {
        let first = try #require(MonthKey(rawValue: start))
        #expect(report.expenseBreakdownMonths(for: period, selected: selected, current: selected) == first...selected)
    }
}

@Test func cashFlowExpensePeriodsRespectTheEarliestSupportedMonth() throws {
    let first = try #require(MonthKey(rawValue: "0001-01"))
    let selected = try #require(MonthKey(rawValue: "0001-04"))
    let report = CashFlowReport(library: Library(), currency: .jpy)
    #expect(report.expenseBreakdownMonths(for: .twentyFourMonths, selected: selected, current: selected) == first...selected)
}

@Test func cashFlowExpenseAllHistoryUsesExpensePostingMonthsThroughTheCurrentMonth() throws {
    let september = try #require(DayKey(rawValue: "2026-09-01"))
    let october = try #require(DayKey(rawValue: "2026-10-31"))
    let november = try #require(DayKey(rawValue: "2026-11-01"))
    let december = try #require(DayKey(rawValue: "2026-12-01"))
    let library = Library([
        .transaction(Transaction(day: september, kind: .income, minorUnits: 20, currency: .jpy)),
        .transaction(Transaction(day: september, minorUnits: 90, currency: .cny)),
        .transaction(Transaction(day: october, minorUnits: 40, currency: .jpy, settlesNextMonth: true)),
        .transaction(Transaction(day: december, minorUnits: 60, currency: .jpy)),
        .transaction(Transaction(day: december, minorUnits: 900, currency: .jpy, settlesNextMonth: true))
    ])
    let report = CashFlowReport(library: library, currency: .jpy)
    let range = try #require(report.expenseBreakdownMonths(for: .allHistory, selected: september.month,
                                                          current: december.month))
    #expect(range == november.month...december.month)
    #expect(report.expenseBreakdown(in: range).map(\.amount) == [100])
    #expect(report.expenseBreakdownMonths(for: .allHistory, selected: september.month, current: october.month) == nil)
}

@Test func cashFlowExpenseBreakdownUsesTheRequestedPostingMonthRange() throws {
    let june = try #require(DayKey(rawValue: "2026-06-01"))
    let august = try #require(DayKey(rawValue: "2026-08-01"))
    let september = try #require(DayKey(rawValue: "2026-09-30"))
    let october = try #require(DayKey(rawValue: "2026-10-01"))
    let november = try #require(DayKey(rawValue: "2026-11-01"))
    let library = Library([
        .transaction(Transaction(day: june, minorUnits: 300, currency: .jpy, category: "Transport")),
        .transaction(Transaction(day: august, minorUnits: 15, currency: .jpy, category: "Groceries")),
        .transaction(Transaction(day: september, minorUnits: 20, currency: .jpy, category: "Groceries")),
        .transaction(Transaction(day: september, minorUnits: 40, currency: .jpy, settlesNextMonth: true,
                                 category: "Transport")),
        .transaction(Transaction(day: october, minorUnits: 25, currency: .jpy, category: " ")),
        .transaction(Transaction(day: october, kind: .income, minorUnits: 900, currency: .jpy, category: "Income")),
        .transaction(Transaction(day: october, minorUnits: 500, currency: .cny, category: "Groceries")),
        .transaction(Transaction(day: november, minorUnits: 700, currency: .jpy, category: "Groceries"))
    ])
    let report = CashFlowReport(library: library, currency: .jpy)

    let breakdown = report.expenseBreakdown(in: august.month...october.month)
    #expect(breakdown.map(\.category) == ["Transport", "Groceries", ""])
    #expect(breakdown.map(\.amount) == [40, 35, 25])
    #expect(breakdown.map(\.share) == [0.4, 0.35, 0.25])

    #expect(report.expenseBreakdown(in: june.month...october.month).map(\.amount) == [340, 35, 25])

    let septemberOnly = report.expenseBreakdown(in: september.month...september.month)
    #expect(septemberOnly.map(\.category) == ["Groceries"])
    #expect(septemberOnly.map(\.share) == [1])
}

@Test func cashFlowExpenseBreakdownIsEmptyForAnIncomeOnlyRange() throws {
    let day = try #require(DayKey(rawValue: "2026-10-01"))
    let income = Transaction(day: day, kind: .income, minorUnits: 800, currency: .jpy)
    let report = CashFlowReport(library: Library([.transaction(income)]), currency: .jpy)
    #expect(report.expenseBreakdown(in: day.month...day.month).isEmpty)
}

@Test func cashFlowExpenseSharesGroupOnlyCategoriesBelowFivePercent() throws {
    let day = try #require(DayKey(rawValue: "2026-10-01"))
    let library = Library([
        .transaction(Transaction(day: day, minorUnits: 910, currency: .jpy, category: "Housing")),
        .transaction(Transaction(day: day, minorUnits: 50, currency: .jpy, category: "Transit")),
        .transaction(Transaction(day: day, minorUnits: 40, currency: .jpy, category: "Books"))
    ])
    let shares = CashFlowReport(library: library, currency: .jpy).expenseBreakdown(in: day.month...day.month)
    #expect(shares.filter(\.groupsInOther).map(\.category) == ["Books"])
    #expect(shares.filter(\.groupsInOther).map(\.amount) == [40])

    let range = day.month...day.month
    let report = CashFlowReport(library: library, currency: .jpy)
    let withEstimate = CashFlowExpenseSummary(
        categories: report.expenseBreakdown(in: range, estimatedSpending: [day.month: 10]),
        months: range
    )
    #expect(withEstimate.individualCategories.map(\.category) == ["Housing", nil])
    #expect(withEstimate.other == 90)
}

@Test func cashFlowExpenseMonthlyAverageIncludesEmptyMonthsAndEstimatedSpending() throws {
    let first = try #require(DayKey(rawValue: "2026-09-01"))
    let last = try #require(DayKey(rawValue: "2026-12-01"))
    let library = Library([.transaction(Transaction(day: first, minorUnits: 600, currency: .jpy))])
    let report = CashFlowReport(library: library, currency: .jpy)
    let range = first.month...last.month
    let summary = CashFlowExpenseSummary(
        categories: report.expenseBreakdown(in: range, estimatedSpending: [last.month: 200]),
        months: range
    )
    #expect(summary.monthCount == 4)
    #expect(summary.total == 800)
    #expect(summary.monthlyAverage == 200)
}

@Test func estimatedSpendingUsesOnlyPositiveGapsBetweenComparableMonthlyTotals() throws {
    let july = try #require(DayKey(rawValue: "2026-07-01"))
    let august = try #require(DayKey(rawValue: "2026-08-01"))
    let september = try #require(DayKey(rawValue: "2026-09-01"))
    let october = try #require(DayKey(rawValue: "2026-10-01"))
    let november = try #require(DayKey(rawValue: "2026-11-01"))
    let bank = Account(name: "Bank", currency: .jpy, opened: july.month)
    let cash = Account(name: "Cash", currency: .jpy, opened: october.month)
    let library = Library([
        .account(bank), .account(cash),
        .balance(Balance(accountID: bank.id, month: july.month, minorUnits: 100)),
        .balance(Balance(accountID: bank.id, month: august.month, minorUnits: 120)),
        .balance(Balance(accountID: bank.id, month: september.month, minorUnits: 150)),
        .balance(Balance(accountID: bank.id, month: october.month, minorUnits: 160)),
        .balance(Balance(accountID: cash.id, month: october.month, minorUnits: 0)),
        .balance(Balance(accountID: bank.id, month: november.month, minorUnits: 170)),
        .transaction(Transaction(day: august, kind: .income, minorUnits: 85, currency: .jpy)),
        .transaction(Transaction(day: august, kind: .income, minorUnits: 900, currency: .cny)),
        .transaction(Transaction(day: september, kind: .income, minorUnits: 20, currency: .jpy)),
        .transaction(Transaction(day: october, kind: .income, minorUnits: 100, currency: .jpy)),
        .transaction(Transaction(day: november, kind: .income, minorUnits: 100, currency: .jpy)),
        .transaction(Transaction(day: september, minorUnits: 20, currency: .jpy, category: "Transit"))
    ])
    let report = CashFlowReport(library: library, currency: .jpy)
    let estimate = report.estimatedSpending(from: BalanceReport(library: library, currency: .jpy), through: november.month)
    #expect(estimate == [august.month: 65])
    let range = august.month...september.month
    #expect(report.expenseBreakdown(in: range).map(\.amount) == [20])
    let breakdown = report.expenseBreakdown(in: range, estimatedSpending: estimate)
    #expect(breakdown.map(\.category) == [nil, "Transit"])
    #expect(breakdown.map(\.amount) == [65, 20])
    #expect(report.expenseBreakdownMonths(for: .allHistory, selected: july.month, current: november.month,
                                          estimatedSpending: estimate) == august.month...november.month)
}

@Test func cashFlowAverageNetPreservesNegativeBalances() throws {
    let month = try #require(MonthKey(rawValue: "2026-10"))
    let average = CashFlowMonthlyAverage(months: month...month, income: 10_000, expenses: 30_000)
    #expect(CashFlowMetric.netIncome.amount(in: average) == -20_000)
    #expect(CashFlowMetric.income.amount(in: average) == 10_000)
    #expect(CashFlowMetric.expense.amount(in: average) == -30_000)
}

@Test func netIncomeProgressDistinguishesProfitAndLossAcrossTheZeroLine() {
    let loss = CashFlowAverageProgress(metric: .netIncome, amount: -1_000, average: 2_000)
    #expect(loss.ratio == -0.5)
    #expect(loss.zero == 0.5)
    #expect(loss.fillEnd < loss.zero)
    #expect((loss.averageMarker ?? 0) > loss.zero)

    let profit = CashFlowAverageProgress(metric: .netIncome, amount: 1_000, average: -2_000)
    #expect(profit.ratio == 0.5)
    #expect(profit.fillEnd > profit.zero)
    #expect((profit.averageMarker ?? 1) < profit.zero)
}

@Test func cashFlowProgressCapsTheFillAndPreservesTheOrdinaryExpenseScale() {
    let loss = CashFlowAverageProgress(metric: .netIncome, amount: -6_000, average: -2_000)
    #expect(loss.ratio == -3)
    #expect(loss.fillEnd == 0)

    let breakEven = CashFlowAverageProgress(metric: .netIncome, amount: 0, average: -2_000)
    #expect(breakEven.ratio == 0)
    #expect(breakEven.fillEnd == breakEven.zero)

    let noBaseline = CashFlowAverageProgress(metric: .netIncome, amount: 1_000, average: 0)
    #expect(noBaseline.ratio == nil)
    #expect(noBaseline.averageMarker == nil)
    #expect(noBaseline.fillEnd == noBaseline.zero)

    let expense = CashFlowAverageProgress(metric: .expense, amount: -1_000, average: -2_000)
    #expect(expense.ratio == 0.5)
    #expect(expense.zero == 0)
    #expect(expense.fillEnd == 1.0 / 3.0)
    #expect(expense.averageMarker == 2.0 / 3.0)
}

@Test func missingSnapshotCreatesAGapAndZeroIsValid() throws {
    let november = try #require(MonthKey(rawValue: "2026-11"))
    let december = november.adding(months: 1)
    let a = Account(name: "Checking", currency: .jpy, opened: november)
    let b = Account(name: "Savings", currency: .jpy, opened: november, closed: november)
    let zero = Balance(accountID: a.id, month: november, minorUnits: 0)
    var library = Library([.account(a), .account(b), .balance(zero)])
    var report = BalanceReport(library: library, currency: .jpy)
    #expect(report.month(november).total == nil)
    #expect(report.month(november).subtotal == 0)
    #expect(report.month(november).missing.map(\.id) == [b.id])
    #expect(BalanceReport(library: library, currency: .jpy, accountID: a.id).month(november).total == 0)
    library.set(.balance(Balance(accountID: b.id, month: november, minorUnits: 410)))
    report = BalanceReport(library: library, currency: .jpy)
    #expect(report.month(november).total == 410)
    #expect(report.month(december).missing.map(\.id) == [a.id])
}

@Test func additionalCurrenciesKeepTheirPrecisionAndEncodeAsCodes() throws {
    let usd = try #require(LedgerCurrency(rawValue: "USD"))
    let krw = try #require(LedgerCurrency(rawValue: "KRW"))
    let kwd = try #require(LedgerCurrency(rawValue: "KWD"))
    #expect(LedgerCurrency(rawValue: "ZZZ") == nil)
    #expect(usd.parse("12.50") == 1250)
    #expect(krw.parse("12.5") == nil)
    #expect(kwd.parse("12.345") == 12345)
    #expect(kwd.parse("12.3456") == nil)
    #expect(kwd.plain(12345) == "12.345")
    #expect(String(decoding: try JSONEncoder().encode(kwd), as: UTF8.self) == "\"KWD\"")
    #expect(try JSONDecoder().decode(LedgerCurrency.self, from: Data("\"JPY\"".utf8)) == .jpy)
}

@Test func balanceHistoryIncludesOldSnapshotsAndMonthsAvailableForBackfill() throws {
    let opening = try #require(MonthKey(rawValue: "2022-01"))
    let closing = try #require(MonthKey(rawValue: "2024-01"))
    let current = try #require(MonthKey(rawValue: "2026-11"))
    let old = Account(name: "Closed", currency: .jpy, opened: opening, closed: closing)
    let active = Account(name: "Open", currency: .jpy, opened: closing)
    let library = Library([
        .account(old), .account(active), .balance(Balance(accountID: old.id, month: opening, minorUnits: 0))
    ])
    let all = BalanceReport(library: library, currency: .jpy)
    #expect(all.history(through: current) == opening...current)
    #expect(all.recordedMonths == [opening])
    let closed = BalanceReport(library: library, currency: .jpy, accountID: old.id)
    #expect(closed.history(through: current) == opening...closing)
}

@Test func monthlyChangeUsesRecordedSubtotalsAndHistoryKeepsEverySnapshot() throws {
    let january = try #require(MonthKey(rawValue: "2026-01"))
    let february = january.adding(months: 1)
    let march = january.adding(months: 2)
    let april = january.adding(months: 3)
    let checking = Account(name: "Checking", currency: .jpy, opened: january)
    let savings = Account(name: "Savings", currency: .jpy, opened: january)
    let first = Balance(accountID: checking.id, month: january, minorUnits: 40)
    let second = Balance(accountID: checking.id, month: february, minorUnits: 0)
    let fourth = Balance(accountID: checking.id, month: april, minorUnits: -10)
    let library = Library([
        .account(checking), .account(savings), .balance(first), .balance(second), .balance(fourth),
        .balance(Balance(accountID: savings.id, month: january, minorUnits: 10))
    ])
    let report = BalanceReport(library: library, currency: .jpy)
    #expect(report.month(february).hasSnapshots)
    #expect(report.month(february).total == nil)
    #expect(report.month(february).change(from: report.previousMonth(before: february)) == -50)
    #expect(report.month(february).change(for: checking.id, from: report.month(january)) == -40)
    #expect(report.month(february).change(for: savings.id, from: report.month(january)) == nil)
    #expect(!report.month(march).hasSnapshots)
    #expect(report.month(april).change(from: report.previousMonth(before: april)) == nil)
    #expect(report.month(april).change(for: checking.id, from: report.month(march)) == nil)
    #expect(report.recordedBalances(for: checking.id) == [fourth, second, first])
}

@MainActor
@Test func accountResetAndDeletionPersistAndStayScoped() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Logbook.store")
    let month = try #require(MonthKey(rawValue: "2026-11"))
    let account = Account(name: "Checking", currency: .jpy, opened: month)
    let other = Account(name: "Savings", currency: .jpy, opened: month)
    let first = Balance(accountID: account.id, month: month, minorUnits: 10)
    let second = Balance(accountID: account.id, month: month.adding(months: 1), minorUnits: 20)
    let otherBalance = Balance(accountID: other.id, month: month, minorUnits: 30)

    do {
        let store = try LogbookStore(url: url)
        try store.save([.account(account), .account(other), .balance(first), .balance(second), .balance(otherBalance)])
        try store.resetAccount(account.id)
        #expect(store.library.accounts == [account, other])
        #expect(store.library.balances == [otherBalance])
    }
    do {
        let store = try LogbookStore(url: url)
        #expect(store.library.accounts == [account, other])
        #expect(store.library.balances == [otherBalance])
        try store.save([.balance(first), .balance(second)])
        #expect(throws: LogbookError.self) { try store.save(removing: [Record.account(account).key]) }
        try store.deleteAccount(account.id)
        #expect(throws: LogbookError.self) { try store.save([.balance(first)]) }
    }
    let store = try LogbookStore(url: url)
    #expect(store.library.accounts == [other])
    #expect(store.library.balances == [otherBalance])
}
