"""Unabhängige Nachrechnung des App-Rechenkerns (RetirementCore) in Python.

Liest – wie die App – nur die benannten Zellen und Bereiche einer exportierten Rentenplanung (.xlsx) und rechnet
daraus Jahr für Jahr. Zwei Zwecke:

1. Sollwerte für die Swift-Tests erzeugen (``tests_erzeugen.py`` → ``ParityTests.swift``), mit erfundenen Daten.
2. Prüfen, ob dieser Rechenweg mit dem Blatt „Simulation“ einer echten Datei übereinstimmt (``tabelle_pruefen.py``).

Wer den Rechenweg in ``Simulator.swift``/``Scenario.swift`` ändert, ändert ihn hier genauso – dann zeigen die Tests,
ob beide Fassungen noch dasselbe rechnen. Die Datei enthält keine persönlichen Zahlen.
"""
import re


def read_named(path):
    """Benannte Zellen (Name → Wert) und benannte Bereiche (Name → Werte) einer .xlsx-Datei."""
    import openpyxl  # nur hier nötig: Die Tests werden ohne zusätzliche Pakete erzeugt

    wbf = openpyxl.load_workbook(path)
    wbv = openpyxl.load_workbook(path, data_only=True)
    named, ranges = {}, {}
    for n, dn in wbf.defined_names.items():
        m = re.match(r"^'?([^'!]+)'?!\$?([A-Z]+)\$?(\d+)(?::\$?([A-Z]+)\$?(\d+))?$", dn.attr_text or '')
        if not m:
            continue
        sh, c0, r0, c1, r1 = m.groups()
        if c1 is None or (c0 == c1 and r0 == r1):
            named[n] = wbv[sh][f'{c0}{r0}'].value
        else:
            ranges[n] = [c.value for row in wbv[sh][f'{c0}{r0}:{c1}{r1}'] for c in row]
    return named, ranges


def read_updates(path):
    """Einträge des Blatts „Updates-Log“ als (Jahr, Parameter, Wert), nach Datum aufsteigend – wie die App."""
    import datetime
    import openpyxl

    ws = openpyxl.load_workbook(path, data_only=True)['Updates-Log']
    entries = []
    for row in ws.iter_rows(min_row=5, max_col=3, values_only=True):
        date, parameter, value = row
        if isinstance(date, (int, float)) and not isinstance(date, bool):
            date = datetime.datetime(1899, 12, 30) + datetime.timedelta(days=date)
        if isinstance(date, datetime.datetime) and isinstance(parameter, str) and parameter \
                and isinstance(value, (int, float)) and not isinstance(value, bool):
            entries.append((date, parameter, float(value)))
    entries.sort(key=lambda e: e[0])
    return [(d.year, p, v) for d, p, v in entries]


def detect_persons(named):
    """Erkennt die beiden Personen wie die App: A hat ein Zeitwertkonto (…AZKPoints_63), B nur …Statutory_63."""
    a = [n[:-len('AZKPoints_63')] for n in named if n.endswith('AZKPoints_63')]
    b = [n[:-len('Statutory_63')] for n in named if n.endswith('Statutory_63')]
    b = [p for p in b if p not in a]
    if len(a) != 1 or len(b) != 1:
        raise ValueError('Personen nicht erkannt: benannte Zellen …AZKPoints_63 und …Statutory_63 fehlen')
    return a[0], b[0]


def model_inputs(named, ranges, A=None, B=None, updates=None):
    """``updates``: Einträge des Updates-Logs als (Jahr, Parameter, Wert), nach Datum aufsteigend."""
    if A is None or B is None:
        A, B = detect_persons(named)
    key = lambda t: t.replace('{A}', A).replace('{B}', B)

    def n(t):
        v = named[key(t)]
        assert isinstance(v, (int, float)), (key(t), v)
        return float(v)

    def o(t, fb=0.0):
        v = named.get(key(t))
        return float(v) if isinstance(v, (int, float)) else fb

    def i(t):
        return int(round(n(t)))

    def text(t):
        v = named.get(key(t))
        return v if isinstance(v, str) else ''

    def person(p):
        return dict(birthYear=i(f'{p}BirthYear'), netSalary=n(f'Salary{p}MonthlyNet'), points=n(f'{p}PersonalPoints2025'),
                    pointsPerYear=n(f'{p}PointsPerYear'), pensionValue=n(f'{p}RentenwertAktuell'),
                    pensionStart63=i(f'PensionStart{p}_63'), pensionStart67=i(f'PensionStart{p}_67'),
                    choose67=text(f'{p}PensionChoice').startswith('67'), pensionStartMonth=i(f'{p}RentenbeginnMonat'),
                    # Ausgangswert aus „Eingaben“; ältere Dateien haben nur PKV…Monthly
                    pkvMonthly=o(f'PKV{p}Startwert', n(f'PKV{p}Monthly')),
                    pkvUpdates=[(y, v) for y, par, v in (updates or []) if par == key(f'PKV{p}Monthly')],
                    pkvRelief=n(f'PKVEntlastung{p}'), pkvReliefStart=i(f'PKVEntlastung{p}Start'),
                    pkvReliefIndexation=n(f'IdxPKVEntlastung{p}'))

    m = {'A': person('{A}'), 'B': person('{B}')}
    m.update(startYear=i('StartYear'), endYear=i('EndYear'), startFraction=min(1.0, max(0.0, o('StartAnteil', 1.0))),
             workStopYear=i('WorkStopYear'), nominalReturn=n('NominalReturn'), inflation=n('Inflation'),
             monthlyNeed=n('MonthlyNeedToday'), etfMonthly=n('ETFMonthly'), initialCapital=n('InitialCapital'),
             initialCostBasisRatio=n('InitialCostBasisRatio'), effTax=n('EffTaxRate'), partialExemption=n('Teilfreistellung'),
             saverAllowance=n('SparerpauschbetragJahr'), solidarity=n('SoliSurcharge'), soliThreshold=n('SoliFreigrenze'),
             soliPhaseIn=n('SoliMilderung'),
             pointsBaseYear=i('PunkteStandJahr'), deductionPerMonth=n('AbschlagProMonat'), statutoryIndexation=n('IdxStatutory'),
             pkvRealGrowth=n('PKVRealGrowth'), pkvSubsidyRate=n('PKVZuschussSatz'), pkvBaseYear=i('PKVStandJahr'),
             pkvDeductibleShare=n('PKVAbzugsAnteil'),
             azkBalance=n('AZKCurrentBalance'), azkSalaryBase=n('AZKAnnualSalaryBase'), azkContributionRate=n('AZKContributionRate'),
             azkContributionStartYear=i('AZKContribStartYear'), azkYears=max(1, i('AZKYears')), azkReleaseMinAge=n('AZKFreistellungAbAlter'),
             azkPointsEnabled=n('AZKPointsSwitch') >= 0.5, pensionCeiling=n('RV_BBG'), averageEarnings=n('RV_Durchschnittsentgelt'),
             azkLumpFifthRule=text('AZKStoerfallFuenftel') == 'Ja', azkLumpSocialRate=n('AZKStoerfallSV'),
             pensionInsuranceRate=n('RVSatzAN'), unemploymentInsuranceRate=n('ALVSatzAN'),
             employeeAllowance=n('ArbeitnehmerPauschbetrag'), flatDeductions=n('Pauschbetraege'), grossSalaryB=n('{B}BruttoGehalt'),
             kk=o('KKFlag') >= 0.5)
    stream = lambda monthly, start, month, idx, share: dict(monthly=monthly, start=start, month=month, idx=idx, share=share)
    m['bavA'] = stream(n('{A}BAVEmployee') + n('{A}BAVEmployer'), 0, 0, n('Idx{A}BAV'), n('TaxShare{A}BAV'))
    m['fioneer'] = dict(active=o('FioneerAktiv') >= 0.5, base=o('FioneerBasisMonat'), growth=o('FioneerZuwachsMonat'),
                        maxYears=o('FioneerBeitragsjahreMax'), referenceYear=o('FioneerStichjahr'))
    m['riesterA'] = stream(n('{A}Riester'), i('{A}RiesterStart'), i('{A}RiesterMonat'), n('Idx{A}Riester'), n('TaxShare{A}Riester'))
    m.update(riesterDeltaA=n('{A}RiesterDelta'), riesterYearsA=max(1.0, n('{A}RiesterJahre')), riesterPensionShareA=o('{A}RiesterRentenAnteil', 1.0),
             riesterCapitalShareA=o('{A}RiesterKapitalAnteil'), riesterAnnuityFactorA=o('{A}RiesterRentenfaktor'))
    m['ruerupA'] = stream(n('{A}Ruerup'), i('RuerupStart'), i('RuerupMonat'), n('Idx{A}Ruerup'), n('TaxShare{A}Ruerup'))
    m.update(ruerupDeltaA=n('{A}RuerupDelta'), ruerupYearsA=max(1.0, n('{A}RuerupJahre')))
    m['dv2A'] = stream(n('{A}DV2Eff'), i('DV2Start'), i('DV2Monat'), n('Idx{A}DV2'), n('TaxShare{A}DV2'))
    m.update(lumpYear=i('LumpYear'), lumpGross=n('LumpGross'), lumpTaxable=n('{A}DV_SteuerpflichtigerAnteil'))
    m.update(bavBBase=n('{B}BAV_2025'), bavBBaseYear=n('{B}BAV_2025_Jahr'), bavBForecast=n('{B}BAV_2044_Prognose'),
             bavBForecastYear=n('{B}BAV_2044_Jahr'), bavBIndexation=n('Idx{B}BAV'), bavBTaxShare=n('TaxShare{B}BAV'),
             bavMaxDeduction=n('VBLAbschlagMax'))
    m['privateB'] = stream(n('{B}Private'), i('{B}PrivateStart'), i('SignalMonat'), n('Idx{B}Private'), n('TaxShare{B}Private'))
    m['riesterB'] = stream(n('{B}Riester'), i('{B}LumpYear'), i('VBLdynMonat'), n('Idx{B}Riester'), n('TaxShare{B}Riester'))
    m.update(riesterBCapital=o('VBLdynKapital'), privateBCapital=o('SignalKapitalReal'), privateBCapitalYear=int(round(o('SignalRegulaerJahr'))),
             privateBCapitalTaxShare=o('SignalKapitalSteuerAnteil'))
    m['bavPayouts'] = dict(uav=int(round(o('BAVUAVRaten'))), mav=int(round(o('BAVMAVRaten'))), fifthRule=o('BAVFuenftelAktiv') >= 0.5,
                           sapStart=int(round(o('SAPBAVStart'))), sapFactor=o('SAPBAVFaktor', 1.0), sapUAV=o('{A}SAPUAVKapital'),
                           sapMAV=o('{A}SAPMAVKapital'), fioStart=int(round(o('FioneerBAVStart'))), fioFactor=o('FioneerBAVFaktor', 1.0),
                           kuBase=o('FioneerKUBasis'), kuSlope=o('FioneerKUSlope'), kmBase=o('FioneerKMBasis'), kmSlope=o('FioneerKMSlope'))
    m['property'] = dict(sellByDefault=o('ImmobilienVerkaufJN') >= 0.5, saleYear=int(round(o('ImmobilienVerkaufJahr', m['workStopYear']))),
                         value=o('ImmobilienWert'), priceIsNominal=text('ImmobilienPreisBasis').startswith('Euro'),
                         monthlyRent=o('ImmobilienMieteMonatlich'), monthlyOwnerCosts=o('ImmobilienEigentuemerkosten'))
    flows = {}
    for y, v in zip(ranges.get('BAVYears', []), ranges.get('SignalMehrbeitragGlobal', [])):
        if isinstance(y, (int, float)) and isinstance(v, (int, float)) and v != 0:
            flows[int(round(y))] = flows.get(int(round(y)), 0.0) + v
    m['extraFlows'] = flows
    m['inheritanceYear'] = int(round(o('ErbeJahr')))
    planned = o('ErbeBetrag') * o('ErbeNetFactor', 1.0)
    if text('ErbeBasis').startswith('Euro'):
        planned /= (1 + m['inflation']) ** max(0, m['inheritanceYear'] - m['startYear'])
    m['inheritancePlanned'] = max(0.0, planned)
    m['inheritanceAmount'] = max(0.0, o('ErbeNettoReal')) if o('ErbeAktiv') >= 0.5 else 0.0
    hz = int(round(o('ZielJahr', m['endYear'])))
    m['horizonYear'] = min(max(hz, m['startYear']), max(m['startYear'], m['endYear']))
    m['tariff'] = dict(basic=n('ESt_Grundfreibetrag'), z1=n('ESt_Zone1_Ende'), z2=n('ESt_Zone2_Ende'), z3=n('ESt_Zone3_Ende'),
                       a1=n('ESt_Koeff_Z1a'), b1=n('ESt_Koeff_Z1b'), a2=n('ESt_Koeff_Z2a'), b2=n('ESt_Koeff_Z2b'), base2=n('ESt_Sockel_Z2'),
                       rate4=n('ESt_Satz_Z4'), ded4=n('ESt_Abzug_Z4'), rate5=n('ESt_Satz_Z5'), ded5=n('ESt_Abzug_Z5'))
    return m


def base_scenario(m):
    p = m['property']
    return dict(workStopYear=m['workStopYear'], nominalReturn=m['nominalReturn'], inflation=m['inflation'], monthlyNeed=m['monthlyNeed'],
                etfMonthly=m['etfMonthly'], initialCapital=m['initialCapital'], personA67=m['A']['choose67'], personB67=m['B']['choose67'],
                sellProperty=p['sellByDefault'], propertySaleYear=p['saleYear'], propertyPrice=p['value'],
                propertyPriceIsNominal=p['priceIsNominal'], propertyMonthlyRent=p['monthlyRent'],
                propertyMonthlyOwnerCosts=p['monthlyOwnerCosts'], inheritanceAmount=m['inheritanceAmount'],
                inheritanceYear=m['inheritanceYear'], horizonYear=m['horizonYear'], stress=None)


def splitting_tax(t, income):
    x = max(0.0, income) / 2
    if x <= t['basic']:
        tax = 0.0
    elif x <= t['z1']:
        y = (x - t['basic']) / 10000
        tax = (t['a1'] * y + t['b1']) * y
    elif x <= t['z2']:
        z = (x - t['z1']) / 10000
        tax = (t['a2'] * z + t['b2']) * z + t['base2']
    elif x <= t['z3']:
        tax = t['rate4'] * x - t['ded4']
    else:
        tax = t['rate5'] * x - t['ded5']
    return 2 * tax


def derive(m, s):
    d = {}
    w, S, kk = s['workStopYear'], m['startYear'], m['kk']
    infl0, infl = m['inflation'], s['inflation']
    a, b = m['A'], m['B']

    def rescale(year):
        return ((1 + infl0) / (1 + infl)) ** max(0, year - S) if kk else 1.0

    def reprice(value, base, year):
        if not kk:
            return value
        return value * (1 + infl0) ** max(0, base - S) / (1 + infl) ** max(0, year - S)

    d['azkGrossTotal'] = m['azkBalance'] + m['azkSalaryBase'] * m['azkContributionRate'] * max(0, w - m['azkContributionStartYear'])
    d['azkAnnualGross'] = d['azkGrossTotal'] / m['azkYears']
    d['azkReleaseAllowed'] = w >= a['birthYear'] + m['azkReleaseMinAge']
    PSA = d['pensionStartA'] = a['pensionStart67'] if s['personA67'] else a['pensionStart63']
    PSB = d['pensionStartB'] = b['pensionStart67'] if s['personB67'] else b['pensionStart63']
    monthsEarlyB = (b['pensionStart67'] - b['pensionStart63']) * 12
    d['pointsB'] = b['points'] + b['pointsPerYear'] * max(0, w - 1 - m['pointsBaseYear'])
    d['accessFactorB'] = 1.0 if s['personB67'] else 1 - m['deductionPerMonth'] * monthsEarlyB
    d['statutoryB'] = d['pointsB'] * b['pensionValue'] * d['accessFactorB']
    monthsEarlyA = (a['pensionStart67'] - a['pensionStart63']) * 12
    employment = a['points'] + a['pointsPerYear'] * max(0, w - 1 - m['pointsBaseYear'])
    azkEarn = min(d['azkAnnualGross'], m['pensionCeiling'])
    releaseMonths = (1.0 if d['azkReleaseAllowed'] else 0.0) * min(m['azkYears'] * 12, max(0, (PSA - w) * 12 + a['pensionStartMonth'] - 1))
    azkPoints = (1.0 if m['azkPointsEnabled'] else 0.0) * releaseMonths / 12 * azkEarn / max(1.0, m['averageEarnings'])
    d['pointsA'] = employment + azkPoints
    d['accessFactorA'] = 1.0 if s['personA67'] else 1 - m['deductionPerMonth'] * monthsEarlyA
    d['statutoryA'] = d['pointsA'] * a['pensionValue'] * d['accessFactorA']
    d['taxShareStatutoryA'] = min(1.0, 0.825 + 0.005 * (PSA - 2023))
    d['taxShareStatutoryB'] = min(1.0, 0.825 + 0.005 * (PSB - 2023))
    span = m['bavBForecastYear'] - m['bavBBaseYear']
    interp = m['bavBBase'] if span == 0 else m['bavBBase'] + (m['bavBForecast'] - m['bavBBase']) * (w - m['bavBBaseYear']) / span
    bavFactor = 1.0 if s['personB67'] else 1 - min(m['bavMaxDeduction'], m['deductionPerMonth'] * monthsEarlyB)
    d['bavB'] = interp * bavFactor / ((1 + infl) ** max(0, PSB - S) if kk else 1.0)
    basePSA = a['pensionStart67'] if a['choose67'] else a['pensionStart63']
    d['bavAMonthly'] = reprice(m['bavA']['monthly'], basePSA, PSA)
    fy = min(m['fioneer']['maxYears'], max(0.0, w - m['fioneer']['referenceYear']))
    d['fioneerMonthly'] = reprice(m['fioneer']['base'] + m['fioneer']['growth'] * fy, basePSA, PSA) if m['fioneer']['active'] else 0.0
    d['dv2AMonthly'] = m['dv2A']['monthly'] * rescale(m['dv2A']['start'])
    d['privateBMonthly'] = m['privateB']['monthly'] * rescale(m['privateB']['start'])
    d['riesterBMonthly'] = m['riesterB']['monthly'] * rescale(m['riesterB']['start'])
    d['riesterBCapital'] = m['riesterBCapital'] * rescale(m['riesterB']['start'])
    d['privateBCapital'] = m['privateBCapital'] * rescale(m['privateBCapitalYear'])
    d['extraFlows'] = {y: v * rescale(y) for y, v in m['extraFlows'].items()}
    yearsPaid = max(0, w - S)
    riesterFull = (m['riesterA']['monthly'] - m['riesterDeltaA'] * max(0.0, 1 - yearsPaid / m['riesterYearsA'])) * rescale(m['riesterA']['start'])
    d['riesterAEffective'] = riesterFull * m['riesterPensionShareA']
    d['riesterACapital'] = riesterFull / m['riesterAnnuityFactorA'] * 10000 * m['riesterCapitalShareA'] if m['riesterAnnuityFactorA'] > 0 else 0.0
    d['ruerupAEffective'] = (m['ruerupA']['monthly'] - m['ruerupDeltaA'] * max(0.0, 1 - yearsPaid / m['ruerupYearsA'])) * rescale(m['ruerupA']['start'])
    plan = m['bavPayouts']

    def installment(year, start, count, amount):
        if count <= 0 or year < start or year >= start + count:
            return 0.0
        base = S if kk else start
        return amount / count / (1 + infl) ** (year - base)

    payouts = {}
    for year in range(S, S + 60):
        sap = (0.0 if plan['uav'] == 0 else installment(year, plan['sapStart'], plan['uav'], plan['sapUAV'] * plan['sapFactor'])) \
            + installment(year, plan['sapStart'], plan['mav'], plan['sapMAV'] * plan['sapFactor'])
        uav = 0.0 if plan['uav'] == 0 else installment(year, plan['fioStart'], plan['uav'], plan['fioFactor'])
        mav = installment(year, plan['fioStart'], plan['mav'], plan['fioFactor'])
        fio = uav * (plan['kuBase'] + plan['kuSlope'] * fy) + mav * (plan['kmBase'] + plan['kmSlope'] * fy) if m['fioneer']['active'] else 0.0
        if sap + fio != 0:
            payouts[year] = sap + fio
    d['bavPayouts'] = payouts
    d['propertyProceeds'] = (s['propertyPrice'] / ((1 + infl) ** max(0, s['propertySaleYear'] - S) if s['propertyPriceIsNominal'] else 1.0)) if s['sellProperty'] else 0.0
    d['propertyAnnualHousing'] = (s['propertyMonthlyRent'] - s['propertyMonthlyOwnerCosts']) * 12 if s['sellProperty'] else 0.0
    d['annualNeedWorkPhase'] = (a['netSalary'] + b['netSalary']) * 12 - s['etfMonthly'] * 12
    return d


def run(m, s, nominal_returns=None):
    d = derive(m, s)
    w, S, infl = s['workStopYear'], m['startYear'], s['inflation']
    a, b, t = m['A'], m['B'], m['tariff']
    eff, exemption = m['effTax'], m['partialExemption']

    def real_factor(idx, since, year):
        return ((1 + idx) / (1 + infl)) ** (year - since)

    def stream(monthly, start, month, idx, since, year):
        if year < start:
            return 0.0
        return monthly * 12 * real_factor(idx, since, year) * ((13 - month) / 12 if year == start else 1.0)

    def soli(est):
        return max(0.0, min(m['solidarity'] * est, m['soliPhaseIn'] * (est - m['soliThreshold'])))

    rows = []
    capital = s['initialCapital']
    basis = s['initialCapital'] * m['initialCostBasisRatio']
    prev_fraction = 1.0
    for year in range(S, m['endYear'] + 1):
        k = year - S
        fraction = m['startFraction'] if k == 0 else 1.0
        work = year < w
        release = d['azkReleaseAllowed'] and w <= year <= w + m['azkYears'] - 1
        lump_out = (not d['azkReleaseAllowed']) and year == w - 1
        salary = (a['netSalary'] + b['netSalary']) * 12 if work else 0.0
        azk = d['azkAnnualGross'] if release else (d['azkGrossTotal'] if lump_out else 0.0)
        PSA, PSB = d['pensionStartA'], d['pensionStartB']
        statA = stream(d['statutoryA'], PSA, a['pensionStartMonth'], m['statutoryIndexation'], S, year)
        bavA = stream(d['bavAMonthly'] + d['fioneerMonthly'], PSA, a['pensionStartMonth'], m['bavA']['idx'], PSA, year)
        rieA = stream(d['riesterAEffective'], m['riesterA']['start'], m['riesterA']['month'], m['riesterA']['idx'], m['riesterA']['start'], year)
        rueA = stream(d['ruerupAEffective'], m['ruerupA']['start'], m['ruerupA']['month'], m['ruerupA']['idx'], m['ruerupA']['start'], year)
        dv2A = stream(d['dv2AMonthly'], m['dv2A']['start'], m['dv2A']['month'], m['dv2A']['idx'], m['dv2A']['start'], year)
        statB = stream(d['statutoryB'], PSB, b['pensionStartMonth'], m['statutoryIndexation'], S, year)
        bavB = stream(d['bavB'], PSB, b['pensionStartMonth'], m['bavBIndexation'], PSB, year)
        rieB = stream(d['riesterBMonthly'], m['riesterB']['start'], m['riesterB']['month'], m['riesterB']['idx'], m['riesterB']['start'], year)
        prvB = stream(d['privateBMonthly'], m['privateB']['start'], m['privateB']['month'], m['privateB']['idx'], m['privateB']['start'], year)
        grossA = statA + bavA + rieA + rueA + dv2A
        grossB = statB + bavB + rieB + prvB
        taxableA = statA * d['taxShareStatutoryA'] + bavA * m['bavA']['share'] + rieA * m['riesterA']['share'] + rueA * m['ruerupA']['share'] + dv2A * m['dv2A']['share']
        taxableB = statB * d['taxShareStatutoryB'] + bavB * m['bavBTaxShare'] + rieB * m['riesterB']['share'] + prvB * m['privateB']['share']
        bavCapital = d['bavPayouts'].get(year, 0.0)
        policy = m['lumpGross'] if year == m['lumpYear'] else 0.0
        partial = (d['riesterACapital'] if year == m['riesterA']['start'] else 0.0) + (d['riesterBCapital'] if year == m['riesterB']['start'] else 0.0)
        privateCapital = d['privateBCapital'] if year == m['privateBCapitalYear'] else 0.0
        inheritance = s['inheritanceAmount'] if (s['inheritanceAmount'] > 0 and year == s['inheritanceYear']) else 0.0
        proceeds = d['propertyProceeds'] if year == s['propertySaleYear'] else 0.0
        lumps = bavCapital + policy + partial + privateCapital + inheritance + proceeds

        def pkv(p):
            # jüngster Updates-Log-Eintrag aus diesem oder einem früheren Jahr, sonst der Wert aus „Eingaben“;
            # in heutige Kaufkraft umgerechnet und ab dem Stand-Jahr real fortgeschrieben
            gueltig = [u for u in p['pkvUpdates'] if u[0] <= year]
            base_year, monthly = gueltig[-1] if gueltig else (m['pkvBaseYear'], p['pkvMonthly'])
            current = monthly * (1 + infl) ** (S - base_year) * (1 + m['pkvRealGrowth']) ** (year - base_year)
            relief = p['pkvRelief'] * real_factor(p['pkvReliefIndexation'], S, year) if year >= p['pkvReliefStart'] else 0.0
            return max(0.0, current - relief) * 12

        premA, premB = pkv(a), pkv(b)
        subsidy = min(premA, m['pkvSubsidyRate'] * statA) + min(premB, m['pkvSubsidyRate'] * statB)
        premiums = premA + premB
        # Einkommensteuer nach Tarif
        fifthAzk = azk if (lump_out and m['azkLumpFifthRule']) else 0.0
        fifthBav = bavCapital * m['bavA']['share'] if m['bavPayouts']['fifthRule'] else 0.0
        taxableLumps = bavCapital * m['bavA']['share'] - fifthBav + (m['lumpTaxable'] if year == m['lumpYear'] else 0.0) + partial \
            + privateCapital * m['privateBCapitalTaxShare']
        regular = azk - fifthAzk + taxableA + taxableB + taxableLumps
        fifth = fifthAzk + fifthBav
        deductions = max(0.0, m['pkvDeductibleShare'] * premiums * (0.5 if work else 1.0) - (0.0 if work else subsidy)) + m['flatDeductions'] \
            + ((m['employeeAllowance'] + m['pensionInsuranceRate'] * min(azk, m['pensionCeiling'])) if (d['azkReleaseAllowed'] and azk > 0) else 0.0)
        if work:
            grossA_sal = m['azkSalaryBase'] * (1 - (m['azkContributionRate'] if year >= m['azkContributionStartYear'] else 0.0))
            salaryBase = grossA_sal + m['grossSalaryB'] - 2 * m['employeeAllowance'] \
                - m['pensionInsuranceRate'] * (min(grossA_sal, m['pensionCeiling']) + min(m['grossSalaryB'], m['pensionCeiling']))
        else:
            salaryBase = 0.0
        raw = salaryBase + regular - deductions
        taxRegular = splitting_tax(t, max(0.0, raw))
        if fifth > 0:
            incomeTax = taxRegular + 5 * (splitting_tax(t, raw + fifth / 5) - taxRegular) if raw >= 0 else 5 * splitting_tax(t, max(0.0, raw + fifth) / 5)
        else:
            incomeTax = taxRegular
        taxAll = incomeTax + soli(incomeTax)
        taxSalary = splitting_tax(t, max(0.0, salaryBase - deductions))
        taxSalaryAll = taxSalary + soli(taxSalary)
        addTax = max(0.0, taxAll - taxSalaryAll)
        social = (m['pensionInsuranceRate'] + m['unemploymentInsuranceRate']) * min(azk, m['pensionCeiling']) if d['azkReleaseAllowed'] else m['azkLumpSocialRate'] * azk
        taxFifth = min(addTax, (incomeTax - taxRegular) * (taxAll / incomeTax if incomeTax > 0 else 1.0)) if fifth > 0 else 0.0
        rateRegular = (addTax - taxFifth) / regular if regular > 0 else 0.0
        rateFifth = taxFifth / fifth if fifth > 0 else 0.0
        azkNet = azk - social - rateRegular * (azk - fifthAzk) - rateFifth * fifthAzk
        pensionsA = grossA - rateRegular * taxableA
        pensionsB = grossB - rateRegular * taxableB
        oneOff = lumps - rateRegular * taxableLumps - rateFifth * fifthBav
        income = salary + azk + grossA + grossB + lumps - addTax - social
        extraPremiums = max(0.0, -d['extraFlows'].get(year, 0.0))
        need = (d['annualNeedWorkPhase'] if work else s['monthlyNeed'] * 12 + premiums - subsidy) \
            + (d['propertyAnnualHousing'] if year >= s['propertySaleYear'] else 0.0)
        spending = need + extraPremiums
        net = fraction * (income - oneOff - spending) + oneOff
        deposit = max(0.0, net)
        withdrawal = max(0.0, -net)
        if k > 0:
            basis /= (1 + infl) ** prev_fraction
        basis = max(0.0, basis)
        gain = min(1.0, max(0.0, (capital - basis) / capital)) if capital > 0 else 0.0
        if withdrawal <= 0:
            required = 0.0
        elif withdrawal * gain * (1 - exemption) <= m['saverAllowance']:
            required = withdrawal
        else:
            required = (withdrawal - m['saverAllowance'] * eff) / (1 - gain * (1 - exemption) * eff)
        available = max(0.0, capital + deposit)
        gross = min(required, available)
        capTax = max(0.0, gross * gain * (1 - exemption) - m['saverAllowance']) * eff if gross < required else required - withdrawal
        shortfall = max(0.0, withdrawal - (gross - capTax))
        nominal = nominal_returns[k] if (nominal_returns is not None and k < len(nominal_returns)) else s['nominalReturn']
        st = s.get('stress')
        if st and st['duration'] > 0 and st['startYear'] <= year < st['startYear'] + st['duration']:
            nominal = st['crashReturn']
        growth = ((1 + nominal) / (1 + infl)) ** fraction
        unclamped = (capital + deposit - required) * growth
        end = max(0.0, (capital + deposit - gross) * growth)
        endBasis = max(0.0, basis + deposit - gross * (1 - gain))
        rows.append(dict(year=year, salary=salary, azkGross=azk, azk=azkNet, pensionsAGross=grossA, pensionsBGross=grossB,
                         pensionsA=pensionsA, pensionsB=pensionsB, lumpsGross=lumps, oneOffPayments=oneOff, pkvPremiums=premiums,
                         pkvSubsidy=subsidy, incomeTax=addTax, socialContributions=social, income=income, need=need,
                         extraPremiums=extraPremiums, spending=spending, deposit=deposit, withdrawal=withdrawal, beginCapital=capital,
                         costBasis=basis, gainRatio=gain, grossWithdrawal=gross, requiredGross=required, taxPaid=capTax, shortfall=shortfall,
                         endCapital=end, unclampedEndCapital=unclamped, nominalReturn=nominal, fraction=fraction,
                         nominalFlowFactor=(1 + infl) ** k, nominalCapitalFactor=(1 + infl) ** (k + m['startFraction'])))
        capital, basis, prev_fraction = end, endBasis, fraction
    return rows, d


def horizon(m, s, rows):
    last = rows[-1]['year']
    return min(s['horizonYear'], last) if s['horizonYear'] > 0 else last


def feasible(m, s, rows):
    h = horizon(m, s, rows)
    return min(r['unclampedEndCapital'] for r in rows if r['year'] <= h) >= 0


def max_monthly_need(m, s, upper=40000.0):
    c = dict(s)
    c['monthlyNeed'] = 0.0
    if not feasible(m, c, run(m, c)[0]):
        return 0.0
    lo, hi = 0.0, upper
    for _ in range(40):
        mid = (lo + hi) / 2
        c['monthlyNeed'] = mid
        if feasible(m, c, run(m, c)[0]):
            lo = mid
        else:
            hi = mid
    return lo
