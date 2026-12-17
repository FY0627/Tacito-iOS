import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 拿导出的真实输入按原来的先后重放一遍，看记成了什么（计划 multi-channel-orders R06）。
/// 输入不在仓库里：`MESSAGE_REPLAY_DIR` 文件夹下的 `replay.json`（账户和输入），没设就跳过；
/// 结果写到同一个文件夹的 `result-<MESSAGE_REPLAY_LABEL>.json`，用改之前、改之后的代码各跑一次再比。
/// 手机的时区由 `MESSAGE_REPLAY_TZ` 给（默认 Asia/Shanghai）
final class MessageReplayTests: XCTestCase {
    struct AccountInput: Decodable {
        var id: String
        var name: String
        var bankID: String?
        var bankName: String
        var last4: String
        var cardType: String
        var currency: String
        var extraCurrencies: [String]
        var archived: Bool
        var deleted: Bool
        var cardNumber: String?
        var accountNumber: String?
        var createdAt: Double
    }

    struct Input: Decodable {
        var id: String
        var text: String
        var source: String
        var sender: String?
        var receivedAt: Double?
        var processedAt: Double
    }

    struct Replay: Decodable {
        var accounts: [AccountInput]
        var inputs: [Input]
    }

    struct RecordOut: Encodable {
        var account: String
        var amount: Int64
        var currency: String
        var direction: String
        var kind: String
        var status: String
        var counterparty: String?
        var time: String?
        var settlement: Int64?
        var charge: String?
        var related: String?
        var id: String
        var evidence: [String]
    }

    struct PendingOut: Encodable {
        var ingest: String
        var reason: String
        var candidates: Int
    }

    struct Output: Encodable {
        var records: [RecordOut]
        var pending: [PendingOut]
        var outcomes: [String: String]
    }

    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 0)
    }

    func testReplay() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["MESSAGE_REPLAY_DIR"] else { throw XCTSkip("没给 MESSAGE_REPLAY_DIR") }
        let folder = URL(fileURLWithPath: dir)
        let replay = try JSONDecoder().decode(Replay.self, from: Data(contentsOf: folder.appendingPathComponent("replay.json")))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: env["MESSAGE_REPLAY_TZ"] ?? "Asia/Shanghai")!
        let clock = Clock()
        let database = try Database.inMemory()
        let backend = LedgerBackend(database: database, calendar: calendar, clock: { clock.now })
        let accounts = replay.accounts.enumerated().map { index, a in
            Account(
                id: a.id, name: a.name, bankID: a.bankID, bankName: a.bankName, last4: a.last4, cardType: CardType(rawValue: a.cardType) ?? .debit,
                currency: CurrencyCode(a.currency), extraCurrencies: a.extraCurrencies.map { CurrencyCode($0) }, paletteID: "ocean", sortOrder: index,
                createdAt: Date(timeIntervalSince1970: a.createdAt), archived: a.archived, deletedAt: a.deleted ? Date(timeIntervalSince1970: a.createdAt) : nil,
                cardNumber: a.cardNumber, accountNumber: a.accountNumber
            )
        }
        try await database.write { db in
            for account in accounts { try AccountDAO.insert(db, account) }
        }
        var outcomes: [String: String] = [:]
        var ingestNames: [String: String] = [:]
        for input in replay.inputs {
            clock.now = Date(timeIntervalSince1970: input.processedAt)
            let result = try await backend.ingest(IngestRequest(
                text: input.text, source: SourceKind(rawValue: input.source) ?? .auto, sender: input.sender,
                receivedAt: input.receivedAt.map { Date(timeIntervalSince1970: $0) }
            ))
            outcomes[input.id] = result.summary
            if let id = result.ingestID { ingestNames[id] = input.id }
        }
        let names = ingestNames, results = outcomes
        let output = try await database.read { db -> Output in
            let evidence = try RecordDAO.allEvidence(db)
            let records = try RecordDAO.allRows(db).map { row -> RecordOut in
                let r = row.record
                return RecordOut(
                    account: r.accountID, amount: r.amountMinor, currency: r.currency.rawValue, direction: r.direction.rawValue, kind: r.kind.rawValue,
                    status: r.status.rawValue, counterparty: r.counterparty, time: r.transactionTime?.sortKey, settlement: r.settlementMinor,
                    charge: r.chargeCurrency?.rawValue, related: r.relatedRecordID, id: r.id,
                    evidence: (evidence[r.id] ?? []).map { names[$0] ?? $0 }
                )
            }
            let pending = try PendingDAO.open(db).map {
                PendingOut(ingest: names[$0.ingestID] ?? $0.ingestID, reason: $0.reason.rawValue, candidates: $0.candidateAccountIDs.count)
            }
            return Output(records: records, pending: pending, outcomes: results)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let label = env["MESSAGE_REPLAY_LABEL"] ?? "run"
        try encoder.encode(output).write(to: folder.appendingPathComponent("result-\(label).json"))
    }
}
