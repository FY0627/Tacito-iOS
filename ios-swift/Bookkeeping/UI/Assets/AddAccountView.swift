import SwiftUI
import PhotosUI
import BKModel
import BKBackend

/// 添加账户：只有一栏名称，不先选银行卡、现金还是电子钱包。输入时下面联想银行、电子钱包和现金的币种
/// （`AccountSuggestions`：银行什么语言都能搜；写「人民币」「日元」「美金」联想那个币种的现金；钱包有支付宝、微信支付、AlipayHK、LINE Pay……），
/// 名称一栏右边写认出来的类型，认错了点它改。银行、钱包认出来时币种按所在地区先填好，卡面用它的配色（自己选过的不动）。
/// 银行卡：卡号后四位（选填）、卡类型、币种（可设为多币种账户）和每个币种的初始余额（选填，不填从 0 开始，紧跟在选好的币种下面）。
/// 不填卡号的卡不按尾号匹配通知（这家银行只添加了这一张卡时，没写卡号的通知照样记到它）。不收集完整卡号、密码或邮箱凭据。
/// 现金、电子钱包：没有卡号这一组，只有币种和初始余额。现金用「记一笔」手动记；
/// 电子钱包认出是哪个钱包（支付宝、微信支付……）时，它发来的、没写银行卡号的通知自动记到这里（`WalletDirectory`）。
struct AddAccountView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var nameText = ""
    /// 从联想里点的；改了名称就不算
    @State private var chosen: AccountSuggestion?
    /// 按名称认出来的（名称改了就重新认）
    @State private var recognized: AccountRecognition?
    @State private var suggestions: [AccountSuggestion] = []
    /// 点名称右边的类型改过的；清空名称时不算
    @State private var kindChoice: AccountKind?
    @FocusState private var nameFocused: Bool
    @State private var last4 = ""
    @State private var cardType: CardType = .debit
    @State private var currency: CurrencyCode?
    /// 自己选过币种：之后认出别的银行也不改
    @State private var currencyTouched = false
    @State private var multiCurrency = false
    @State private var extraCurrencies: [CurrencyCode] = []
    @State private var balances: [CurrencyCode: BalanceInput] = [:]
    @State private var paletteID = "ocean"
    @State private var paletteTouched = false
    /// 卡面用自己的照片（默认不用，选配色）
    @State private var useOwnPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoID: String?
    @State private var importingPhoto = false
    /// 这次选过的图片；没保存或换掉的在离开时删除
    @State private var importedPhotoIDs: [String] = []
    @State private var keptPhotoID: String?
    @State private var saving = false
    @State private var errorText: String?

    private var trimmedName: String { nameText.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 名称还空着时不知道是哪一类：卡号这些先不出现
    private var kind: AccountKind? {
        guard !trimmedName.isEmpty else { return nil }
        return kindChoice ?? recognized?.kind ?? .wallet
    }

    /// 这张卡的币种，主币种在前
    private var currencies: [CurrencyCode] {
        guard let currency else { return [] }
        return [currency] + (multiCurrency ? extraCurrencies.filter { $0 != currency } : [])
    }

    /// 银行卡是哪家银行：认出来的，或者（钱包改成银行卡时）名称正好是名录里的叫法
    private var bankEntry: BankEntry? {
        if case .bank(let entry) = recognized?.match { return entry }
        return BankCatalog.exactMatch(trimmedName)
    }

    /// 电子钱包是哪个
    private var walletOption: WalletOption? {
        if case .wallet(let option) = recognized?.match { return option }
        return nil
    }

    /// 现金、电子钱包存进账户的名称：写的就是钱包的名称时存中文名称（换语言时跟着换），其他照写的存
    private var pocketName: String {
        if let walletOption, trimmedName == walletOption.name.loc { return walletOption.name }
        return trimmedName
    }

    private var isValid: Bool {
        guard let kind, currency != nil else { return false }
        if kind == .card, !last4.isEmpty, !Account.isValidLast4(last4) { return false }
        return currencies.allSatisfy { balance($0).wrappedValue.value($0) != .invalid }
    }

    /// 没填过的币种：信用卡默认是欠款
    private func balance(_ code: CurrencyCode) -> Binding<BalanceInput> {
        Binding { balances[code] ?? BalanceInput(isDebt: kind == .card && cardType == .credit) } set: { balances[code] = $0 }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        TextField("账户名称", text: $nameText, prompt: Text("银行卡、现金或电子钱包"))
                            .focused($nameFocused)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                        if let kind {
                            kindMenu(kind)
                        }
                    }
                    ForEach(suggestions) { item in
                        Button { choose(item) } label: { AccountSuggestionRow(suggestion: item) }
                    }
                }
                // 现金、电子钱包没有卡号，这一组不出现
                if kind == .card {
                    Section("卡片") {
                        TextField("卡号后四位（选填）", text: $last4)
                            .keyboardType(.numberPad)
                            .onChange(of: last4) { _, value in
                                let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
                                if digits != value { last4 = digits }
                            }
                            .accessibilityHint("四位数字，保留开头的 0")
                        Picker("卡类型", selection: $cardType) {
                            ForEach(CardType.cardCases, id: \.self) { Text($0.displayName.loc).tag($0) }
                        }
                    }
                }
                Section("币种与初始余额") {
                    CurrencyLink(title: multiCurrency ? "主币种" : "币种", currency: primaryCurrency)
                    if let currency {
                        OpeningBalanceRow(currency: currency, label: multiCurrency ? currency.localizedName : nil, input: balance(currency))
                    }
                    if kind == .card {
                        Toggle("多币种账户", isOn: $multiCurrency)
                    }
                    if multiCurrency, kind == .card {
                        NavigationLink {
                            CurrencyPicker(title: "其他币种", selection: $extraCurrencies, multiple: true, fixed: currency)
                        } label: {
                            LabeledContent("其他币种", value: extrasSummary)
                        }
                        ForEach(currencies.dropFirst(), id: \.self) { code in
                            OpeningBalanceRow(currency: code, label: code.localizedName, input: balance(code))
                        }
                    }
                }
                // 先选用不用自己的照片；不用（默认）才列出配色
                Section("卡面") {
                    Toggle("用自己的照片", isOn: $useOwnPhoto.animation())
                    if useOwnPhoto {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            HStack {
                                Label(photoID == nil ? "从相册选择图片" : "更换图片", systemImage: "photo")
                                Spacer()
                                if importingPhoto {
                                    ProgressView()
                                } else if let photoID, let image = CardFaceImages.shared.image(photoID) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .aspectRatio(AppLayout.cardAspect, contentMode: .fill)
                                        .frame(width: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                            }
                        }
                        .disabled(importingPhoto)
                    } else {
                        PaletteGrid(selection: Binding(get: { paletteID }, set: { paletteID = $0; paletteTouched = true }))
                            .padding(.vertical, 4)
                    }
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red) }
                }
            }
            // 第一栏离上面的标题和按钮和流水详情一样近（`RecordDetailView`），不空一大块
            .contentMargins(.top, 6, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 14)
            .navigationTitle("添加账户")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark") { Task { await save() } }.disabled(!isValid || saving)
                }
            }
            .onChange(of: nameText) { _, text in
                if let chosen, text != chosen.title { self.chosen = nil }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { kindChoice = nil }
                refresh()
            }
            .onChange(of: cardType) { _, type in
                for (code, input) in balances where input.text.isEmpty { balances[code]?.isDebt = type == .credit }
            }
            .onChange(of: kind) { _, kind in
                if kind != .card { multiCurrency = false }
                for (code, input) in balances where input.text.isEmpty { balances[code]?.isDebt = kind == .card && cardType == .credit }
            }
            .onChange(of: photoItem) { _, item in
                if let item { Task { await importPhoto(item) } }
            }
            .task {
                // 银行和币种的搜索列表第一次要查系统名称、算拼音，先在后台准备好
                await CurrencyCatalog.prepare()
                await AccountSuggestions.prepare()
            }
        }
        // 整个添加页关掉时（不是推进选币种页时）：删除没用上的图片
        .onDisappear {
            CardFaceImages.shared.discard(importedPhotoIDs.filter { $0 != keptPhotoID })
        }
    }

    /// 名称右边认出来的类型；点开可以改
    private func kindMenu(_ kind: AccountKind) -> some View {
        Menu {
            Picker("类型", selection: Binding { kind } set: { kindChoice = $0 }) {
                ForEach(AccountKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 3) {
                Text(kind.title)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.subheadline)
            .foregroundStyle(Color.secondary)
        }
        .fixedSize()
        .accessibilityLabel("类型")
        .accessibilityValue(kind.title)
    }

    /// 名称改了以后：重新联想、重新认；认出银行、钱包或币种时先填好币种和卡面配色（自己选过的不动）
    private func refresh() {
        suggestions = chosen == nil ? AccountSuggestions.search(nameText) : []
        recognized = chosen.map { AccountRecognition(kind: $0.kind, match: $0) } ?? AccountSuggestions.recognize(nameText)
        guard let match = recognized?.match else { return }
        if !currencyTouched, let code = match.currency { setPrimary(code) }
        if !paletteTouched, let palette = match.paletteID { paletteID = palette }
    }

    /// 选主币种：选的是其他币种之一时，和原来的主币种互换
    private var primaryCurrency: Binding<CurrencyCode?> {
        Binding { currency } set: { newValue in
            guard let newValue else { return }
            currencyTouched = true
            setPrimary(newValue)
        }
    }

    private func setPrimary(_ code: CurrencyCode) {
        guard code != currency else { return }
        if let index = extraCurrencies.firstIndex(of: code) {
            if let old = currency { extraCurrencies[index] = old } else { extraCurrencies.remove(at: index) }
        }
        currency = code
    }

    private var extrasSummary: String {
        let extras = currencies.dropFirst()
        return extras.isEmpty ? L("请选择") : extras.map(\.localizedName).joined(separator: L("、"))
    }

    /// 点了一项联想：名称换成它的名称，类型按它
    private func choose(_ item: AccountSuggestion) {
        chosen = item
        kindChoice = nil
        nameText = item.title
        nameFocused = false
        refresh()
    }

    /// 选好的照片缩小、裁成卡片比例存起来（和卡面编辑一样）
    private func importPhoto(_ item: PhotosPickerItem) async {
        importingPhoto = true
        defer {
            importingPhoto = false
            photoItem = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CardFaceImages.ImportError.unreadable }
            let id = try await Task.detached(priority: .userInitiated) {
                try CardFaceImages.importImage(data, pixelWidth: 1080, aspect: AppLayout.cardAspect)
            }.value
            importedPhotoIDs.append(id)
            photoID = id
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? L("无法读取这张图片")
        }
    }

    /// 账户添加好以后换上自己的照片；文字用白色，在大多数照片上更清楚
    private func applyPhoto(to account: Account) async {
        guard useOwnPhoto, let photoID else { return }
        try? await store.updateCardFace(accountID: account.id, paletteID: paletteID, face: CardFace(imageID: photoID))
        keptPhotoID = photoID
    }

    private func save() async {
        guard let kind, let currency else { return }
        saving = true
        defer { saving = false }
        if let pocketType = kind.pocketType {
            let name = pocketName
            var opening: Int64?
            if case .valid(let minor) = balance(currency).wrappedValue.value(currency) { opening = minor }
            do {
                let account = try await store.addAccount(.pocket(
                    name: name, type: pocketType, currency: currency, paletteID: paletteID, openingBalanceMinor: opening,
                    walletID: kind == .wallet ? walletOption?.storedID : nil
                ))
                await applyPhoto(to: account)
                dismiss()
            } catch BackendError.invalidAccount(.duplicateAccount) {
                errorText = L("已经有一个叫「\(name.loc)」的\(pocketType.displayName.loc)账户。")
            } catch {
                errorText = L("保存失败：\(error.localizedDescription)")
            }
            return
        }
        let entry = bankEntry
        let bankName = entry?.name ?? trimmedName
        let draft = AccountDraft(
            name: cardName(entry), bankID: entry?.id, bankName: bankName,
            // 没填卡号：尾号存成占位，不显示（`Account.hasTail`）
            last4: last4.isEmpty ? Account.placeholderLast4 : last4, cardType: cardType, currency: currency, paletteID: paletteID,
            openingBalanceMinor: openings[currency],
            extraCurrencies: Array(currencies.dropFirst()), extraOpeningBalances: openings.filter { $0.key != currency }
        )
        do {
            // 加卡后不带去设置自动记账：新手引导里设置，之后在「我的 › 快捷指令」
            let account = try await store.addAccount(draft)
            await applyPhoto(to: account)
            errorText = nil
            dismiss()
        } catch BackendError.invalidAccount(let reason) {
            switch reason {
            case .duplicateAccount where last4.isEmpty:
                let title = AccountLabel(
                    name: Account.defaultName(bankName: bankName, cardType: cardType), bankName: bankName, last4: draft.last4, cardType: cardType
                ).localizedName
                errorText = L("已经添加过没填卡号的\(title)。")
            case .duplicateAccount: errorText = L("已经添加过这张卡（同一银行、同一尾号、同一卡类型）。")
            case .invalidLast4: errorText = L("后四位必须是 4 位数字。")
            case .emptyBank, .emptyName: errorText = L("请填写银行。")
            case .invalidCardNumber: errorText = L("卡号格式不正确。")
            case .invalidAccountNumber: errorText = L("账号格式不正确。")
            }
        } catch {
            errorText = L("保存失败：\(error.localizedDescription)")
        }
    }

    /// 各币种填了的初始余额
    private var openings: [CurrencyCode: Int64] {
        var result: [CurrencyCode: Int64] = [:]
        for code in currencies {
            if case .valid(let minor) = balance(code).wrappedValue.value(code) { result[code] = minor }
        }
        return result
    }

    /// 银行卡的账户名称：只写了银行的名称时空着（用默认名称「招商银行借记卡」）；写了别的（「招商银行工资卡」）照写的存
    private func cardName(_ entry: BankEntry?) -> String {
        guard let entry else { return "" }
        let onlyBank = BankCatalog.exactMatch(trimmedName)?.id == entry.id || trimmedName == entry.name.loc
        return onlyBank ? "" : trimmedName
    }
}

/// 名称下面联想的一项：名称，下面是英文或当地名称和地区（现金写币种代码），右边是类型。
/// 颜色用 `Color.primary` / `Color.secondary`：按钮里的层级样式 `.primary` 会跟着强调色变成蓝色
private struct AccountSuggestionRow: View {
    let suggestion: AccountSuggestion

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title).foregroundStyle(Color.primary)
                Text(suggestion.detail)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(suggestion.kind.title)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
