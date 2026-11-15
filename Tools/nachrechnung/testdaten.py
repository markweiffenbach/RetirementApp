"""Erfundene Testdaten für die Swift-Tests – einzige Quelle für ``Fixtures.swift`` und die Sollwerte in ``ParityTests.swift``.

Die Namen entsprechen den benannten Zellen der Tabelle; die Werte haben nichts mit echten Finanzdaten zu tun.
"""
NUM = {
    "StartYear": 2026, "EndYear": 2070, "StartAnteil": 0.5, "WorkStopYear": 2035,
    "NominalReturn": 0.05, "Inflation": 0.02, "MonthlyNeedToday": 3000, "ETFMonthly": 500,
    "InitialCapital": 200000, "InitialCostBasisRatio": 0.8,
    "EffTaxRate": 0.26375, "Teilfreistellung": 0.3, "SparerpauschbetragJahr": 2000,
    "SoliSurcharge": 0.055, "SoliFreigrenze": 40700, "SoliMilderung": 0.119,
    "PunkteStandJahr": 2025, "AbschlagProMonat": 0.003, "IdxStatutory": 0.015,
    "PKVRealGrowth": 0.01, "PKVZuschussSatz": 0.07, "PKVStandJahr": 2026, "PKVAbzugsAnteil": 0.8,
    "AZKCurrentBalance": 10000, "AZKAnnualSalaryBase": 60000, "AZKContributionRate": 0.1,
    "AZKContribStartYear": 2027, "AZKYears": 3, "AZKFreistellungAbAlter": 58, "AZKPointsSwitch": 1,
    "RV_BBG": 100000, "RV_Durchschnittsentgelt": 50000, "AZKStoerfallSV": 0.02,
    "RVSatzAN": 0.093, "ALVSatzAN": 0.013, "ArbeitnehmerPauschbetrag": 1230, "Pauschbetraege": 276,
    "KimBruttoGehalt": 40000, "KKFlag": 1,
    "AlexBirthYear": 1975, "KimBirthYear": 1976,
    "SalaryAlexMonthlyNet": 2500, "SalaryKimMonthlyNet": 2000,
    "AlexPersonalPoints2025": 30, "KimPersonalPoints2025": 25,
    "AlexPointsPerYear": 1.0, "KimPointsPerYear": 0.8,
    "AlexRentenwertAktuell": 40, "KimRentenwertAktuell": 40,
    "PensionStartAlex_63": 2038, "PensionStartAlex_67": 2042,
    "PensionStartKim_63": 2039, "PensionStartKim_67": 2043,
    "AlexRentenbeginnMonat": 9, "KimRentenbeginnMonat": 7,
    "PKVAlexMonthly": 500, "PKVKimMonthly": 450,
    "PKVEntlastungAlex": 100, "PKVEntlastungAlexStart": 2040, "IdxPKVEntlastungAlex": 0,
    "PKVEntlastungKim": 80, "PKVEntlastungKimStart": 2041, "IdxPKVEntlastungKim": 0,
    "AlexBAVEmployee": 100, "AlexBAVEmployer": 50, "IdxAlexBAV": 0.01, "TaxShareAlexBAV": 1.0,
    "FioneerAktiv": 1, "FioneerBasisMonat": 60, "FioneerZuwachsMonat": 5, "FioneerBeitragsjahreMax": 12, "FioneerStichjahr": 2025,
    "BAVUAVRaten": 1, "BAVMAVRaten": 3, "BAVFuenftelAktiv": 0, "SAPBAVStart": 2038, "SAPBAVFaktor": 0.95,
    "AlexSAPUAVKapital": 30000, "AlexSAPMAVKapital": 12000, "FioneerBAVStart": 2039, "FioneerBAVFaktor": 1.0,
    "FioneerKUBasis": 8000, "FioneerKUSlope": 500, "FioneerKMBasis": 6000, "FioneerKMSlope": 400,
    "AlexRiester": 100, "AlexRiesterDelta": 40, "AlexRiesterJahre": 15, "AlexRiesterStart": 2041, "AlexRiesterMonat": 1,
    "IdxAlexRiester": 0, "TaxShareAlexRiester": 1.0, "AlexRiesterRentenAnteil": 0.7, "AlexRiesterKapitalAnteil": 0.3,
    "AlexRiesterRentenfaktor": 30,
    "AlexRuerup": 80, "AlexRuerupDelta": 30, "AlexRuerupJahre": 16, "RuerupStart": 2042, "RuerupMonat": 5,
    "IdxAlexRuerup": 0, "TaxShareAlexRuerup": 0.92,
    "AlexDV2Eff": 50, "DV2Start": 2042, "DV2Monat": 9, "IdxAlexDV2": 0, "TaxShareAlexDV2": 0.17,
    "LumpYear": 2045, "LumpGross": 40000, "AlexDV_SteuerpflichtigerAnteil": 10000,
    "KimBAV_2025": 300, "KimBAV_2025_Jahr": 2025, "KimBAV_2044_Prognose": 500, "KimBAV_2044_Jahr": 2044,
    "IdxKimBAV": 0.01, "TaxShareKimBAV": 1.0, "VBLAbschlagMax": 0.108,
    "KimPrivate": 150, "KimPrivateStart": 2036, "SignalMonat": 12, "IdxKimPrivate": 0, "TaxShareKimPrivate": 0.18,
    "SignalKapitalReal": 20000, "SignalRegulaerJahr": 2040, "SignalKapitalSteuerAnteil": 0.5,
    "KimRiester": 90, "KimLumpYear": 2041, "VBLdynMonat": 9, "IdxKimRiester": 0, "TaxShareKimRiester": 1.0, "VBLdynKapital": 5000,
    "ImmobilienVerkaufJN": 0, "ImmobilienVerkaufJahr": 2040, "ImmobilienWert": 300000,
    "ImmobilienMieteMonatlich": 900, "ImmobilienEigentuemerkosten": 200,
    "ErbeAktiv": 0, "ErbeNettoReal": 0, "ErbeJahr": 2050, "ErbeBetrag": 50000, "ErbeNetFactor": 1, "ZielJahr": 2065,
    "ESt_Grundfreibetrag": 12348, "ESt_Zone1_Ende": 17799, "ESt_Zone2_Ende": 69878, "ESt_Zone3_Ende": 277825,
    "ESt_Koeff_Z1a": 914.51, "ESt_Koeff_Z1b": 1400, "ESt_Koeff_Z2a": 173.1, "ESt_Koeff_Z2b": 2397,
    "ESt_Sockel_Z2": 1034.87, "ESt_Satz_Z4": 0.42, "ESt_Abzug_Z4": 11135.63, "ESt_Satz_Z5": 0.45, "ESt_Abzug_Z5": 19470.38,
    "AlexAZKPoints_63": 1, "AlexStatutory_63": 1, "KimStatutory_63": 1,
}
TXT = {"AlexPensionChoice": "63 (mit Abschlag)", "KimPensionChoice": "67 (ohne Abschlag)", "AZKStoerfallFuenftel": "Ja",
       "ImmobilienPreisBasis": "heutiger Kaufkraft", "ErbeBasis": "heutiger Kaufkraft"}
EXTRA_FLOWS = {2027: -600.0, 2028: -620.0, 2029: -640.0}


def named(overrides=None):
    d = dict(NUM); d.update(TXT)
    if overrides: d.update(overrides)
    return d


def ranges(flows=None):
    flows = EXTRA_FLOWS if flows is None else flows
    years = list(range(2026, 2086))
    return {'BAVYears': years, 'SignalMehrbeitragGlobal': [flows.get(y, 0.0) for y in years]}
