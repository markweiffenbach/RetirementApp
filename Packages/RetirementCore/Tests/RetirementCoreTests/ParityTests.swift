import XCTest
@testable import RetirementCore

/// Zahlenvergleich mit der Tabelle: Die Sollwerte stammen aus einer unabhängigen Nachrechnung desselben Rechenwegs
/// (`Tools/nachrechnung/nachrechnung.py`), die mit dem Blatt „Simulation“ der Tabelle Jahr für Jahr übereinstimmt.
/// Eingaben sind rein synthetisch. Erzeugt von `Tools/nachrechnung/tests_erzeugen.py` – nicht von Hand ändern.
final class ParityTests: XCTestCase {
    /// Der Plan der Fixture, mit Versicherungs-Mehrbeiträgen.
    func testBasis() throws {
        let m = try Fixtures.inputs(extraFlows: Fixtures.extraFlows)
        let s = m.baseScenario
        let result = Simulator.run(m, scenario: s)
        let expected: [Double] = [
            205963.6604, 217580.2387, 229517.8927, 241786.0661, 255073.8915, 268752.5354, 282833.4923, 297328.595,
            312250.0243, 287200.4, 261253.1217, 236041.0991, 226497.14, 220009.6992, 224849.8249, 220853.0649,
            199781.2381, 189163.5804, 187920.2709, 225482.5274, 224446.9327, 222880.4672, 220765.7113, 218084.8766,
            214819.7845, 210951.8443, 206462.031, 201289.5498, 195393.7217, 188753.6535, 181347.9269, 173154.573,
            164151.0465, 154314.2, 143620.2573, 132044.7874, 119562.6769, 106148.1032, 91774.5066, 76414.5624,
            60040.1525, 42622.3359, 24131.3198, 4536.4295, 0.0
        ]
        XCTAssertEqual(result.rows.count, expected.count)
        for (row, capital) in zip(result.rows, expected) {
            XCTAssertEqual(row.endCapital, capital, accuracy: 0.01, "Depot Ende \(row.year)")
        }
        XCTAssertEqual(result.rows.map(\.totalIncome).reduce(0, +), 1770921.448, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.spending).reduce(0, +), 2171242.366, accuracy: 0.05)
        XCTAssertEqual(result.totalIncomeTax, 4466.348, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.socialContributions).reduce(0, +), 6148.0, accuracy: 0.05)
        XCTAssertEqual(result.totalTaxPaid, 46048.723, accuracy: 0.05)
        XCTAssertEqual(result.totalShortfall, 13209.233, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.azk).reduce(0, +), 51852.0, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsA).reduce(0, +), 595668.132, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsB).reduce(0, +), 515699.187, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.oneOffPayments).reduce(0, +), 121702.13, accuracy: 0.05)
        XCTAssertEqual(result.isFeasible, true)
        XCTAssertEqual(SustainableSpending.maxMonthlyNeed(m, scenario: s), 3111.59, accuracy: 0.01)
    }

    /// Arbeitsende vor dem Freistellungsalter (Zeitwertkonto auf einmal, Fünftelregelung), höhere Einkommen, andere Inflation und Rendite, Immobilienverkauf zum Euro-Preis, Erbe.
    func testLumpSumAndProperty() throws {
        let m = try Fixtures.inputs(overrides: ["AlexPersonalPoints2025": .number(60), "AlexRentenwertAktuell": .number(45), "KimBruttoGehalt": .number(70_000), "AZKAnnualSalaryBase": .number(120_000), "AZKCurrentBalance": .number(150_000)], extraFlows: Fixtures.extraFlows)
        var s = m.baseScenario
        s.workStopYear = 2031
        s.personA67 = true
        s.personB67 = false
        s.inflation = 0.03
        s.nominalReturn = 0.06
        s.sellProperty = true
        s.propertySaleYear = 2033
        s.propertyPrice = 350000.0
        s.propertyPriceIsNominal = true
        s.propertyMonthlyRent = 1000.0
        s.propertyMonthlyOwnerCosts = 250.0
        s.inheritanceAmount = 80000.0
        s.inheritanceYear = 2050
        s.monthlyNeed = 3500.0
        s.etfMonthly = 800.0
        s.initialCapital = 150000.0
        s.horizonYear = 2070
        let result = Simulator.run(m, scenario: s)
        let expected: [Double] = [
            157038.1884, 170880.2471, 185111.2244, 199742.7824, 322671.0963, 274480.2802, 224274.428, 458613.7483,
            404700.5367, 348501.7235, 290119.0077, 230951.8987, 194416.9856, 151777.9223, 126441.8094, 90817.6838,
            52728.5162, 35463.5051, 16708.3997, 36871.086, 17440.9102, 0.0, 0.0, 0.0, 59382.8442, 37404.991,
            14031.4858, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
        ]
        XCTAssertEqual(result.rows.count, expected.count)
        for (row, capital) in zip(result.rows, expected) {
            XCTAssertEqual(row.endCapital, capital, accuracy: 0.01, "Depot Ende \(row.year)")
        }
        XCTAssertEqual(result.rows.map(\.totalIncome).reduce(0, +), 1924410.027, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.spending).reduce(0, +), 2740450.282, accuracy: 0.05)
        XCTAssertEqual(result.totalIncomeTax, 100216.962, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.socialContributions).reduce(0, +), 3960.0, accuracy: 0.05)
        XCTAssertEqual(result.totalTaxPaid, 32965.159, accuracy: 0.05)
        XCTAssertEqual(result.totalShortfall, 589957.798, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.azk).reduce(0, +), 106306.2, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsA).reduce(0, +), 716835.037, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsB).reduce(0, +), 360604.985, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.oneOffPayments).reduce(0, +), 472773.893, accuracy: 0.05)
        XCTAssertEqual(result.isFeasible, false)
        XCTAssertEqual(SustainableSpending.maxMonthlyNeed(m, scenario: s), 2592.098, accuracy: 0.01)
    }

    /// Versorgungskonten als einmaliges Kapital mit Fünftelregelung, ohne Kaufkraft-Korrektur, Start am 1. Januar.
    func testFifthRuleOnCapital() throws {
        let m = try Fixtures.inputs(overrides: ["BAVMAVRaten": .number(1), "BAVFuenftelAktiv": .number(1), "KKFlag": .number(0), "StartAnteil": .number(1), "AlexSAPUAVKapital": .number(300_000), "AlexSAPMAVKapital": .number(120_000)])
        var s = m.baseScenario
        s.workStopYear = 2036
        s.inflation = 0.025
        let result = Simulator.run(m, scenario: s)
        let expected: [Double] = [
            211024.3902, 222317.6681, 233886.3917, 245737.2793, 257877.2129, 270313.2425, 283052.5899, 296102.653,
            309471.0104, 323165.4253, 298818.8672, 275370.4962, 566615.5581, 575981.7318, 582070.4484, 582884.0656,
            569696.7558, 566963.4141, 573610.7536, 618736.4943, 625290.2924, 631304.6519, 636764.5783, 641642.4702,
            645848.6277, 649368.9185, 652189.1116, 654294.8528, 655671.6405, 656304.802, 656179.47, 655280.5595,
            653592.7449, 651100.4376, 647787.7638, 643638.5426, 638636.2646, 632764.0707, 626004.731, 618340.624,
            609753.7167, 600225.5435, 589737.1869, 578269.2574, 565801.8733
        ]
        XCTAssertEqual(result.rows.count, expected.count)
        for (row, capital) in zip(result.rows, expected) {
            XCTAssertEqual(row.endCapital, capital, accuracy: 0.01, "Depot Ende \(row.year)")
        }
        XCTAssertEqual(result.rows.map(\.totalIncome).reduce(0, +), 2032574.4, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.spending).reduce(0, +), 2180044.244, accuracy: 0.05)
        XCTAssertEqual(result.totalIncomeTax, 102866.515, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.socialContributions).reduce(0, +), 6784.0, accuracy: 0.05)
        XCTAssertEqual(result.totalTaxPaid, 50525.644, accuracy: 0.05)
        XCTAssertEqual(result.totalShortfall, 0.0, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.azk).reduce(0, +), 57216.0, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsA).reduce(0, +), 540808.892, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsB).reduce(0, +), 498114.234, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.oneOffPayments).reduce(0, +), 396435.274, accuracy: 0.05)
        XCTAssertEqual(result.isFeasible, true)
        XCTAssertEqual(SustainableSpending.maxMonthlyNeed(m, scenario: s), 4049.313, accuracy: 0.01)
    }

    /// Das Depot wird leer; ein spätes Erbe füllt es wieder.
    func testDepletedDepot() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.workStopYear = 2030
        s.monthlyNeed = 6000.0
        s.inheritanceAmount = 100000.0
        s.inheritanceYear = 2060
        let result = Simulator.run(m, scenario: s)
        let expected: [Double] = [
            205963.6604, 218197.8857, 230791.9412, 262847.9714, 180003.2068, 93988.0566, 4727.5333, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 47366.056, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
        ]
        XCTAssertEqual(result.rows.count, expected.count)
        for (row, capital) in zip(result.rows, expected) {
            XCTAssertEqual(row.endCapital, capital, accuracy: 0.01, "Depot Ende \(row.year)")
        }
        XCTAssertEqual(result.rows.map(\.totalIncome).reduce(0, +), 1425011.806, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.spending).reduce(0, +), 3654064.478, accuracy: 0.05)
        XCTAssertEqual(result.totalIncomeTax, 10288.161, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.socialContributions).reduce(0, +), 560.0, accuracy: 0.05)
        XCTAssertEqual(result.totalTaxPaid, 14138.102, accuracy: 0.05)
        XCTAssertEqual(result.totalShortfall, 2013572.182, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.azk).reduce(0, +), 18546.088, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsA).reduce(0, +), 512516.548, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsB).reduce(0, +), 460756.454, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.oneOffPayments).reduce(0, +), 217192.716, accuracy: 0.05)
        XCTAssertEqual(result.isFeasible, false)
        XCTAssertEqual(SustainableSpending.maxMonthlyNeed(m, scenario: s), 1769.143, accuracy: 0.01)
    }

    /// Neue PKV-Beiträge im Updates-Log (gültig ab dem Jahr ihres Datums, in Euro dieses Jahres), Ausgangswert aus „Eingaben“ in PKV…Startwert, Inflation 2,5 %.
    func testPKVUpdates() throws {
        let m = try Fixtures.inputs(overrides: ["PKVAlexStartwert": .number(480), "PKVAlexMonthly": .number(650)], extraFlows: Fixtures.extraFlows, updatesLog: [Fixtures.update("PKVAlexMonthly", year: 2028, month: 1, day: 1, value: 600.0), Fixtures.update("PKVKimMonthly", year: 2030, month: 1, day: 1, value: 520.0), Fixtures.update("PKVAlexMonthly", year: 2031, month: 7, day: 1, value: 650.0)])
        var s = m.baseScenario
        s.inflation = 0.025
        let result = Simulator.run(m, scenario: s)
        let expected: [Double] = [
            205460.6959, 216006.6379, 226792.4932, 237824.2967, 249771.2308, 262009.5535, 274546.3719, 287388.9663,
            300544.7947, 273095.6978, 244797.5396, 217192.7551, 203160.3188, 191689.4768, 190802.0832, 181047.2194,
            155075.0151, 138437.4387, 130522.7032, 161874.1303, 153234.7841, 143604.2265, 132960.8058, 121282.5586,
            108547.1811, 94732.0013, 79813.9508, 63769.5367, 46574.8145, 28205.3604, 8636.244, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
        ]
        XCTAssertEqual(result.rows.count, expected.count)
        for (row, capital) in zip(result.rows, expected) {
            XCTAssertEqual(row.endCapital, capital, accuracy: 0.01, "Depot Ende \(row.year)")
        }
        XCTAssertEqual(result.rows.map(\.totalIncome).reduce(0, +), 1622933.082, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.spending).reduce(0, +), 2211485.4, accuracy: 0.05)
        XCTAssertEqual(result.totalIncomeTax, 1585.703, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.socialContributions).reduce(0, +), 6148.0, accuracy: 0.05)
        XCTAssertEqual(result.totalTaxPaid, 31379.084, accuracy: 0.05)
        XCTAssertEqual(result.totalShortfall, 298472.131, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.azk).reduce(0, +), 51852.0, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsA).reduce(0, +), 521356.769, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.pensionsB).reduce(0, +), 446997.194, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\.oneOffPayments).reduce(0, +), 116727.119, accuracy: 0.05)
        XCTAssertEqual(result.isFeasible, false)
        XCTAssertEqual(SustainableSpending.maxMonthlyNeed(m, scenario: s), 2639.213, accuracy: 0.01)
    }
}
