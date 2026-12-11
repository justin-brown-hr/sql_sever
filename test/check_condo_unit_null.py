#!/usr/bin/env python3
"""R16/R17 (SQL Server): SDAT rows without CondoUnit on accounts not in MA are flagged
Properties; MA records keep their LUCategory placement (R17: exactly as R15, blank MA
units included); SDAT-only Condos have unit numbers; later SDAT/MA changes and R15- or
R16-loaded databases convert in place; the R15 StreetSuffix regressions stay fixed.
2026-12-03: an SDAT row without CondoUnit at a C Number Building address (8008 at 8 RULE CT,
C000808) is a Unit of that Building, not flagged; loaded earlier, it is not moved.
R18 (2026-12-09): the client renamed PROPERTY.CondoUnitNullFlag to CondoUnitInd. R16/R17 are
run on a layout with the old name; the R18 layout check and the report name the sp_rename fix;
after the rename an R17-loaded database is unchanged by R18.
R19 (2026-12-10, client answers): a Condo record without a unit number (MA row or SDAT row on an
MA Condo) is a Property; an SDAT row without CondoUnit whose account is not in MA takes the type of
the MA record at the same street address (not flagged; conflicting MA types: flagged UNKNWN), except
at a C Number Building address. Earlier loads convert in place where safe; an account that would
need a second root (numbered Unit plus blank row) goes to review.
CONTAINER defaults to uprtest."""
import re
import types
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
src = (ROOT / 'test/check_cnumber_buildings.py').read_text()
t = types.ModuleType('t')
t.__file__ = str(ROOT / 'test/check_cnumber_buildings.py')
exec(compile(src[:src.index('\ntry:\n    # 1. Fresh')], 'cnb', 'exec'), t.__dict__)
sql, load = t.sql, t.load
R15, R16 = t.R15, t.R16
REPORT = (ROOT / 'scripts/report_condo_unit_ind.sql').read_text()
R17 = t.git_loader('cb089e5')   # delivered 2026-12-03 R17 (column CondoUnitNullFlag)

FIXTURE = """
IF COL_LENGTH(N'dbo.MAIncomingTableX1', N'StreetSuffix') IS NULL ALTER TABLE dbo.MAIncomingTableX1 ADD StreetSuffix NVARCHAR(10) NULL;
GO
INSERT dbo.MAIncomingTableX1(MasterAddressID,Account,StreetNumber,StreetSuffix,StreetName,StreetType,Unit,City,ZipCode,LUCategory) VALUES
(800001,'08000005','5',NULL,'RULE','CT',NULL,'TEST CITY','20850','Single Family Detached'),
(800002,'08000006','6',NULL,'RULE','CT',NULL,'TEST CITY','20850','Condominium'),
(800003,'08000007','7',NULL,'RULE','CT','71','TEST CITY','20850','Condominium'),
(800009,'08000009','9',NULL,'RULE','CT',NULL,'TEST CITY','20850','Condominium'),
(800004,'C000808','8',NULL,'RULE','CT','1','TEST CITY','20850','Multi-Family'),
(800005,'C000808','18',NULL,'RULE','CT','2','TEST CITY','20850','Multi-Family'),
(800011,'C000701','500','A','SUFFIX','CT','1','TEST CITY','20850','Multi-Family'),
(800012,'C000701','500','B','SUFFIX','CT','2','TEST CITY','20850','Multi-Family'),
(800013,'C000701','502',NULL,'SUFFIX','CT','3','TEST CITY','20850','Multi-Family'),
(800021,'00700011','600','A','SOLE','CT',NULL,'TEST CITY','20850','Multi-Family'),
(800022,'00700011','600','B','SOLE','CT',NULL,'TEST CITY','20850','Multi-Family'),
(800031,'00700021','822','A','ALLSUF','PIKE','A','TEST CITY','20850','Retail'),
(800032,'00700021','822','B','ALLSUF','PIKE','B','TEST CITY','20850','Retail'),
(800051,'08100001','51',NULL,'RULE','CT',NULL,'TEST CITY','20850','Single Family Detached'),
(800052,'08100002','52',NULL,'RULE','CT','1','TEST CITY','20850','Condominium'),
(800053,'08100003','53',NULL,'RULE','CT',NULL,'TEST CITY','20850','Single Family Detached'),
(800054,'08100004','53',NULL,'RULE','CT','5','TEST CITY','20850','Condominium'),
(800055,'08100005','55',NULL,'RULE','CT','1','TEST CITY','20850','Condominium'),
(800056,'08100005','55',NULL,'RULE','CT',NULL,'TEST CITY','20850','Condominium');
INSERT dbo.SDATIncomingTableX1(RealPropertyTaxInformationID,AccountNumber,Parcel,Owner,YearBuilt,DwellingUnits,PremisesNumber,PremisesStreetName,PremisesStreetType,PremisesCity,PremisesState,PremisesZipCode,CondoUnit) VALUES
(8001,'08000001','P1','OWNER 1',1990,1,'1','RULE','CT','TEST CITY','MD','20850','101'),
(8002,'08000002','P2','OWNER 2',1991,0,'2','RULE','CT','TEST CITY','MD','20850',NULL),
(8003,'08000003',NULL,'OWNER 3',1992,1,'3','RULE','CT','TEST CITY','MD','20851','NULL'),
(8041,'08000004','P4','OWNER 4',1993,1,'4','RULE','CT','TEST CITY','MD','20850','401'),
(8042,'08000004','P4','OWNER 4',1993,1,'4','RULE','CT','TEST CITY','MD','20850',NULL),
(8005,'08000005','P5','OWNER 5',1994,1,'5','RULE','CT','TEST CITY','MD','20850',NULL),
(8006,'08000006','P6','OWNER 6',1995,1,'6','RULE','CT','TEST CITY','MD','20850',NULL),
(8007,'08000007','P7','OWNER 7',1996,1,'7','RULE','CT','TEST CITY','MD','20850',NULL),
(8008,'08000008','P8','OWNER 8',1997,1,'8','RULE','CT','TEST CITY','MD','20850',NULL),
(8011,'07000101',NULL,'OWNER U1',NULL,1,'500','SUFFIX','CT','TEST CITY','MD','20850','101'),
(8012,'07000102',NULL,'OWNER U2',NULL,1,'500','SUFFIX','CT','TEST CITY','MD','20850','102'),
(8021,'00700011',NULL,'OWNER SOLE',NULL,1,'600','SOLE','CT','TEST CITY','MD','20850',NULL),
(8031,'00700021',NULL,'OWNER RETAIL',NULL,1,'822','ALLSUF','PIKE','TEST CITY','MD','20850',NULL),
(8051,'08100051','P51','OWNER 51',2000,1,'51','RULE','CT','TEST CITY','MD','20850',NULL),
(8052,'08100052','P52','OWNER 52',2000,1,'52','RULE','CT','TEST CITY','MD','20850',NULL),
(8053,'08100053','P53','OWNER 53',2000,1,'52','RULE','CT','TEST CITY','MD','20850','2'),
(8054,'08100054','P54','OWNER 54',2000,1,'53','RULE','CT','TEST CITY','MD','20850',NULL),
(8055,'08100055','P55','OWNER 55',2000,1,'51','RULE','CT','TEST CITY','MD','20999',NULL);
"""
PLACE = """SELECT CONVERT(VARCHAR(20), v.id) + '|' + ISNULL(et.Description, '-') + '|' + ISNULL(rt.Description, '-') + '|'
 + ISNULL(CONVERT(VARCHAR(1), p.CondoUnitInd), '-') + '|' + ISNULL(un.UnitNumber, '-')
FROM (VALUES {ids}) v(id)
LEFT JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = 'KDAT' AND x.IdentifierType = 'SOURCE_RECORD_ID' AND x.IdentifierValue = CONVERT(VARCHAR(20), v.id)
LEFT JOIN dbo.UPR u ON u.UPRID = x.UPRID LEFT JOIN dbo.REF_ENTITYTYPE et ON et.EntityTypeID = u.EntityTypeID
OUTER APPLY (SELECT TOP 1 r.UPRID, r.EntityTypeID FROM dbo.UPR_CLOSURE c JOIN dbo.UPR r ON r.UPRID = c.AncestorUPRID
  WHERE c.DescendantUPRID = u.UPRID AND r.ParentUPRID IS NULL) root
LEFT JOIN dbo.REF_ENTITYTYPE rt ON rt.EntityTypeID = root.EntityTypeID
LEFT JOIN dbo.PROPERTY p ON p.UPRID = root.UPRID LEFT JOIN dbo.UNIT un ON un.UPRID = u.UPRID ORDER BY v.id;"""
IDS = (8001, 8002, 8003, 8005, 8006, 8007, 8008, 8011, 8012, 8021, 8031, 8041, 8042, 8051, 8052, 8053, 8054, 8055)


def placed(db, ids=IDS):
    return dict(x.split('|', 1) for x in sql(db, PLACE.format(ids=','.join(f'({i})' for i in ids))).splitlines())


def metric(output, name):
    return int(re.search(rf'^\d+\|[^|]+\| *{re.escape(name)}\|(\d+)$', output, re.M)[1])


def root(db, account):
    return sql(db, f"SELECT CONVERT(VARCHAR(20), u.UPRID) + '|' + e.Description FROM dbo.UPR u JOIN dbo.REF_ENTITYTYPE e "
               f"ON e.EntityTypeID = u.EntityTypeID WHERE u.ParentUPRID IS NULL AND u.AccountNumber = '{account}' ORDER BY u.UPRID;").splitlines()


SDAT_ONLY = ("NOT EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE m JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = m.DescendantUPRID "
             "WHERE m.AncestorUPRID = c.UPRID AND x.SourceSystem = 'ADDRESS_MASTER')")


def condo_ok(db):
    """SDAT-only Condos: without a numbered Unit, blank Units (both expected 0)."""
    return sql(db, "SELECT COUNT(*) FROM dbo.CONDO c WHERE " + SDAT_ONLY + " AND NOT EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE cl "
               "JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID WHERE cl.AncestorUPRID = c.UPRID AND un.UnitNumber IS NOT NULL); "
               "SELECT COUNT(*) FROM dbo.CONDO c JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = c.UPRID "
               "JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID WHERE un.UnitNumber IS NULL AND " + SDAT_ONLY + ";").splitlines()


# Every MA record: entity, root type, root account, unit number, address.
MA_PLACE = """SELECT x.IdentifierValue + '|' + et.Description + '|' + rt.Description + '|' + root.AccountNumber + '|'
 + ISNULL(un.UnitNumber, '-') + '|' + ISNULL(a.NormalizedAddress, '-')
FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR u ON u.UPRID = x.UPRID
JOIN dbo.REF_ENTITYTYPE et ON et.EntityTypeID = u.EntityTypeID
CROSS APPLY (SELECT TOP 1 r.AccountNumber, r.EntityTypeID FROM dbo.UPR_CLOSURE c JOIN dbo.UPR r ON r.UPRID = c.AncestorUPRID
  WHERE c.DescendantUPRID = u.UPRID AND r.ParentUPRID IS NULL) root
JOIN dbo.REF_ENTITYTYPE rt ON rt.EntityTypeID = root.EntityTypeID
OUTER APPLY (SELECT TOP 1 ad.NormalizedAddress FROM dbo.UPR_CLOSURE c JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = c.AncestorUPRID
  JOIN dbo.ADDRESS ad ON ad.AddressID = ua.AddressID WHERE c.DescendantUPRID = u.UPRID ORDER BY c.[Level], ua.PrimaryInd DESC) a
LEFT JOIN dbo.UNIT un ON un.UPRID = u.UPRID
WHERE x.SourceSystem = 'ADDRESS_MASTER' AND x.IdentifierType = 'SOURCE_RECORD_ID' AND root.AccountNumber NOT IN ({skip})
ORDER BY x.IdentifierValue;"""
SUFFIX_FIX = "'C000701','07000101','07000102','00700011'"   # R15 StreetSuffix regressions (C000701 units), fixed in R16


SHAPE = """SELECT r.AccountNumber + '|' + e.Description + '|' + CONVERT(VARCHAR(1), ISNULL(p.CondoUnitInd, 0)) + '|' + ISNULL(p.OwnerName, '-') + '|' + ISNULL(p.Parcel, '-')
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UNIT u ON u.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UPR_ADDRESS a ON a.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UPR_CONTACT a ON a.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.EXTERNAL_IDENTIFIER_XREF a ON a.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
FROM dbo.UPR r JOIN dbo.REF_ENTITYTYPE e ON e.EntityTypeID = r.EntityTypeID LEFT JOIN dbo.PROPERTY p ON p.UPRID = r.UPRID
WHERE r.ParentUPRID IS NULL AND r.AccountNumber NOT IN ({skip}) ORDER BY 1;"""


def ma_place(db, skip=SUFFIX_FIX):
    return sql(db, MA_PLACE.format(skip=skip))


def build(label):
    db = t.new_database(label)
    t.client_layout(db)
    sql(db, FIXTURE)
    return db


def rename_flag(db, old, new):
    """R16/R17 used PROPERTY.CondoUnitNullFlag; the 12/9 layout names it CondoUnitInd."""
    sql(db, f"EXEC sp_rename N'dbo.PROPERTY.{old}', N'{new}', N'COLUMN';")


def build_old_name(label):
    db = build(label)
    rename_flag(db, 'CondoUnitInd', 'CondoUnitNullFlag')
    return db


# R19: 8006 / 8007 are SDAT rows without CondoUnit on MA Condo accounts: a Condo record without a
# unit number is a Property (not flagged). 8006 shares it with the blank MA row 800002.
# 8008 (account not in MA, no CondoUnit) is at C000808's 8 RULE CT Building: its Unit, no number.
# 8051 / 8052: account not in MA, MA has the address under another account (SF / Condo): type from
# MA, not flagged. 8053 has a CondoUnit: Condo. 8054: MA types at 53 RULE CT differ: flagged.
# 8055: same street as 8051 but another ZIP: flagged.
EXPECTED = {
    '8001': 'Unit|Condo|-|101', '8002': 'Property|Property|1|-', '8003': 'Property|Property|1|-',
    '8005': 'Property|Property|0|-', '8006': 'Property|Property|0|-', '8007': 'Property|Property|0|-',
    '8008': 'Unit|Complex|-|-', '8011': 'Unit|Complex|-|101', '8012': 'Unit|Complex|-|102',
    '8021': 'Unit|Property|0|-', '8031': 'Property|Property|0|-', '8041': 'Unit|Condo|-|401', '8042': 'Property|Property|1|-',
    '8051': 'Property|Property|0|-', '8052': 'Property|Property|0|-', '8053': 'Unit|Condo|-|2',
    '8054': 'Property|Property|1|-', '8055': 'Property|Property|1|-'}
TYPES = {'08100051': 'SF', '08100052': 'CONDO', '08100054': 'UNKNWN', '08100055': 'UNKNWN',
         '08000006': 'CONDO', '08000009': 'CONDO'}


def types(db, accounts=TYPES):
    rows = sql(db, "SELECT u.AccountNumber + '|' + pt.PropertyTypeCode FROM dbo.UPR u JOIN dbo.PROPERTY p ON p.UPRID = u.UPRID "
               "JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeID = p.PropertyTypeID WHERE u.ParentUPRID IS NULL AND u.AccountNumber IN ("
               + ','.join(f"'{a}'" for a in accounts) + ");").splitlines()
    return dict(r.split('|') for r in rows)


def review(db):
    """Type-change review rows: source | SDAT account | MA account."""
    return sorted(sql(db, "SELECT IncomingSourceSystem + '|' + ISNULL(SDAT_AccountNumber, '-') + '|' + ISNULL(MA_Account, '-') "
                      "FROM dbo.UPRMATCHREVIEW_Q WHERE Decision LIKE 'CondoUnit changed%';").splitlines())


# Accounts with a numbered Unit and a blank one (MA row or SDAT row) that an earlier release loaded as one
# Condo: R19 makes the blank row a Property, which needs a second root -> review, nothing moved.
HELD = ('00031023', '08000007', '08100005')
HELD_REVIEW = ['ADDRESS_MASTER|-|00031023', 'ADDRESS_MASTER|-|08100005', 'KDAT|08000007|-']
HELD_SKIP = ",".join(f"'{a}'" for a in HELD)


def grid(output, issue):
    return sorted(re.findall(rf'^{re.escape(issue)}\|\d+\|(\w+)\|', output, re.M))
try:
    db = build('CondoNull')
    out = load(db)
    assert 'UPR MAIN LOADER 2026-12-10 R19' in out and 'Record layout check passed.' in out
    assert placed(db) == EXPECTED, {k: (v, EXPECTED[k]) for k, v in placed(db).items() if v != EXPECTED[k]}
    assert condo_ok(db) == ['0', '0'], condo_ok(db)
    # R19: MA Condo rows without a unit number are Properties (type CONDO); MA records are never flagged.
    assert root(db, '08000009')[0].endswith('|Property') and root(db, '08000006')[0].endswith('|Property')
    # 08100005: one MA row with a Unit, one without -> a Condo and a Property of the same account.
    assert sorted(r.split('|')[1] for r in root(db, '08100005')) == ['Condo', 'Property'], root(db, '08100005')
    assert types(db) == TYPES, types(db)
    assert sql(db, "SELECT COUNT(*) FROM dbo.PROPERTY p JOIN dbo.UPR u ON u.UPRID = p.UPRID WHERE p.CondoUnitInd = 1 "
               "AND EXISTS (SELECT 1 FROM dbo.MAIncomingTableX1 m WHERE m.Account = u.AccountNumber);") == '0'
    row = sql(db, "SELECT p.OwnerName, p.Parcel, pt.PropertyTypeCode, a.NormalizedAddress, (SELECT COUNT(*) FROM dbo.UPR b WHERE b.ParentUPRID = u.UPRID), "
              "(SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UNIT n ON n.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = u.UPRID) "
              "FROM dbo.UPR u JOIN dbo.PROPERTY p ON p.UPRID = u.UPRID JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeID = p.PropertyTypeID "
              "JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = u.UPRID AND ua.PrimaryInd = 1 JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID WHERE u.AccountNumber = '08000002';")
    assert row == 'OWNER 2|P2|UNKNWN|2 RULE CT TEST CITY 20850|1|0', row
    print('PASS: SDAT-only rows without CondoUnit are flagged Properties (Property -> Building); a Condo record without a unit '
          'number is a Property (MA and SDAT); a type from the MA record at the same address clears the flag', flush=True)

    flagged = int(sql(db, 'SELECT COUNT(*) FROM dbo.PROPERTY WHERE CondoUnitInd = 1;'))
    assert sql(db, 'SELECT COUNT(*) FROM dbo.PROPERTY WHERE CondoUnitInd IS NULL;') == '0'
    total, with_unit = (int(x) for x in sql(db, "SELECT COUNT(*) FROM dbo.SDATIncomingTableX1; SELECT COUNT(*) FROM dbo.SDATIncomingTableX1 "
                        "WHERE NULLIF(NULLIF(LTRIM(RTRIM(CondoUnit)), ''), 'NULL') IS NOT NULL;").splitlines())
    none = metric(out, 'SDAT rows without a CondoUnit')
    parts = [metric(out, 'of these: ' + x) for x in ('rejected to Review_Q', 'account in MA, follow MA (not flagged)',
                                                   'account not in MA, at a C Number Building address: Unit, not flagged',
                                                   'account not in MA, type from the MA record at the same address: Property, not flagged',
                                                   'account not in MA, loaded as flagged Property')]
    assert metric(out, 'SDAT rows with a CondoUnit') == with_unit and with_unit + none == total and sum(parts) == none, (total, with_unit, none, parts)
    assert metric(out, 'Flagged Properties in database') == metric(out, 'Flagged Properties touched by this run') == flagged
    assert metric(out, 'SDAT-only Condos without a numbered Unit (expected 0)') == 0
    assert metric(out, 'SDAT-only Condo Units without a unit number (expected 0)') == 0
    assert metric(out, 'MA Condos without a numbered Unit (expected 0)') == 0
    assert metric(out, 'MA Condo Units without a unit number (expected 0)') == 0
    assert parts[3] == 2 and metric(out, 'of which: MA records at the same address differ in type') == 1, parts   # 8051, 8052; 8054
    # MA rows 800002, 800009, 800056 and the standard seed's 00031023 row; SDAT rows 8006, 8007.
    assert metric(out, 'MA Condo rows without a unit number, loaded as Property') == 4, out[-4000:]
    assert metric(out, 'SDAT rows on an MA Condo without CondoUnit, loaded as Property') == 2
    zips = sum(int(x) for x in re.findall(r'^CondoUnitInd = 1\|ZIP / City\|[^|]*\|(\d+)$', out, re.M))
    assert zips == parts[-1], (zips, parts)
    assert metric(out, 'of these: account not in MA, at a C Number Building address: Unit, not flagged') == 1
    report = sql(db, REPORT)
    assert re.search(rf'^1\. Totals\|\d+\|{flagged}\|', report, re.M), report[:500]
    assert sum(int(x) for x in re.findall(r'^2\. By ZIP / City\|.*\|(\d+)$', report, re.M)) == flagged
    print('PASS: statistics reconcile (rows with/without CondoUnit, review, MA, flagged) and the standalone report agrees', flush=True)

    rerun = load(db)
    assert placed(db) == EXPECTED and metric(rerun, 'Flag set or cleared, or UNKNWN type set from MA, on existing Properties') == 0
    assert re.search(r'^Row audit entries written +: 0$', rerun, re.M), rerun[-1500:]
    print('PASS: unchanged rerun writes nothing', flush=True)

    # Later files: 8002 gains a CondoUnit; 8003's account appears in MA; 8001 loses its CondoUnit (numbered Unit -> review).
    before = {a: root(db, a) for a in ('08000001', '08000002', '08000003')}
    sql(db, """UPDATE dbo.SDATIncomingTableX1 SET CondoUnit = '2A' WHERE RealPropertyTaxInformationID = 8002;
UPDATE dbo.SDATIncomingTableX1 SET CondoUnit = NULL WHERE RealPropertyTaxInformationID = 8001;
INSERT dbo.MAIncomingTableX1(MasterAddressID,Account,StreetNumber,StreetName,StreetType,City,ZipCode,LUCategory)
VALUES (800041,'08000003','3','RULE','CT','TEST CITY','20851','Single Family Detached');""")
    out = load(db)
    now = placed(db, (8001, 8002, 8003))
    assert now == {'8001': 'Unit|Condo|-|101', '8002': 'Unit|Condo|-|2A', '8003': 'Property|Property|0|-'}, now
    assert root(db, '08000002') == [before['08000002'][0].replace('Property', 'Condo')], root(db, '08000002')
    assert root(db, '08000003') == before['08000003'] and root(db, '08000001') == before['08000001']
    assert metric(out, 'Properties converted to Condo (unit number now present)') == 1 and metric(out, 'Type changes sent to review') == 1
    assert sql(db, "SELECT COUNT(*) FROM dbo.PROPERTY p JOIN dbo.UPR u ON u.UPRID = p.UPRID WHERE u.AccountNumber = '08000002'; "
               "SELECT COUNT(*) FROM dbo.UPRMATCHREVIEW_Q WHERE SDAT_AccountNumber = '08000001' AND Decision LIKE 'CondoUnit changed%';").splitlines() == ['0', '1']
    assert condo_ok(db) == ['0', '0']
    again = load(db)
    assert metric(again, 'Review_Q inserted') == 0 and re.search(r'^Row audit entries written +: 0$', again, re.M), again[-1500:]
    # and back: blank again -> its Unit is numbered, so review, never a second root
    sql(db, 'UPDATE dbo.SDATIncomingTableX1 SET CondoUnit = NULL WHERE RealPropertyTaxInformationID = 8002;')
    load(db)
    assert len(root(db, '08000002')) == 1
    print('PASS: later CondoUnit / MA changes convert in place with the same UPRID, unsafe ones go to review, no second root', flush=True)

    # MA records are placed exactly as R15 placed them (the R15 StreetSuffix regressions aside), except
    # R19's MA Condo rows without a unit number: same account and address, a Property instead of a
    # blank Condo Unit (800002, 800009, 800056 and the standard seed's record 50).
    up, fresh = build('CondoNullUp'), build('CondoNullFresh')
    load(up, R15)
    load(fresh)
    a, b = ma_place(up), ma_place(fresh)
    blank_ma = ('50|', '800002|', '800009|', '800056|')
    a = '\n'.join(l.replace('|Unit|Condo|', '|Property|Property|', 1) if l.startswith(blank_ma) else l for l in a.splitlines())
    assert a and a == b and sum(l.startswith(blank_ma) for l in b.splitlines()) == 4, \
        '\n'.join(__import__('difflib').unified_diff(a.splitlines(), b.splitlines(), lineterm=''))
    print(f'PASS: every MA record is placed exactly as R15 placed it ({len(b.splitlines())} MA records), except the 4 MA '
          f'Condo rows without a unit number, now Properties at the same address', flush=True)

    # A database R15 already loaded, upgraded by R19: Condos whose records have no unit number convert in
    # place (same UPRID); everything else equals a fresh load except the accounts sent to review.
    old_roots = {a: root(up, a) for a in ('08000002', '08000003', '08000006', '08000008', '08000009')}
    held = {a: root(up, a) for a in HELD + ('08000004',)}
    out = load(up)
    assert metric(out, 'Existing Condos converted to Property (no unit numbers)') >= 5
    for account, was in old_roots.items():
        assert root(up, account) == [was[0].replace('Condo', 'Property')], (account, was, root(up, account))
    assert {a: root(up, a) for a in held} == held
    keep = [i for i in IDS if i not in (8011, 8012, 8021, 8031, 8041, 8042)]
    # Loaded before the column existed: ordinary Properties keep flag NULL.
    # 8008 was an R15 Condo: loaded before, so not moved to C000808 (LOADED_ELSEWHERE, as in R11), and
    # not given the MA type at its address ("Unless there is CNUMBER"): a flagged Property, as in R17.
    # 8007 stays R15's blank Unit of Condo 08000007 (review).
    expected = {str(i): EXPECTED[str(i)] for i in keep} | {'8005': 'Property|Property|-|-', '8007': 'Unit|Condo|-|-',
                                                           '8008': 'Property|Property|1|-'}
    assert placed(up, keep) == expected, {k: (v, expected[k]) for k, v in placed(up, keep).items() if v != expected[k]}
    assert types(up) == TYPES, types(up)
    assert metric(out, 'Type changes sent to review') == 4, out[-3000:]
    assert review(up) == sorted(HELD_REVIEW + ['KDAT|08000004|-']), review(up)
    assert metric(out, 'MA Condo Units without a unit number (expected 0)') == 3
    assert grid(out, 'MA Condo with a blank Unit (earlier load; see review)') == list(HELD), out[-3000:]
    # 08000004 (one SDAT row with, one without CondoUnit) keeps R15's blank SDAT Unit (review), and the check lists it.
    assert grid(out, 'SDAT-only Condo without unit number') == ['08000004'], out[-3000:]
    assert '|LOADED_ELSEWHERE|' in out
    # 00700021 / suffix accounts differ by R15's regressions.
    skip = "'08000004','00700021','08000008','C000808'," + HELD_SKIP + ',' + SUFFIX_FIX
    a, b = sql(up, SHAPE.format(skip=skip)), sql(fresh, SHAPE.format(skip=skip))
    assert a == b, '\n'.join(__import__('difflib').unified_diff(a.splitlines(), b.splitlines(), lineterm=''))
    again = load(up)
    assert re.search(r'^Row audit entries written +: 0$', again, re.M) and metric(again, 'Review_Q inserted') == 0, again[-1500:]
    print(f'PASS: an R15-loaded database converts in place to the same result as a fresh load ({len(b.splitlines())} roots compared); '
          f'the 4 accounts that would need a second root go to review (source columns follow the rows); rerun idempotent', flush=True)

    # A database R16 already loaded: R16 made MA Condo accounts without unit numbers Properties of type
    # CONDO (flagged when an SDAT row joined). R19 keeps them Properties (same UPRID), not flagged.
    up16 = build_old_name('CondoNullUp16')
    load(up16, R16)
    r16 = {a: root(up16, a) for a in ('08000006', '08000009')}
    assert all(len(v) == 1 and v[0].endswith('|Property') for v in r16.values()), r16
    held = {a: root(up16, a) for a in HELD}
    # R18 on the old column name: the layout check names the sp_rename fix and changes nothing.
    old_shape = SHAPE.format(skip="''").replace('p.CondoUnitInd', 'p.CondoUnitNullFlag')
    before = sql(up16, old_shape + ' SELECT COUNT(*) FROM dbo.AuditLog;')
    stopped = sql(up16, t.LOADER.replace('UPRXDB_TEST', up16), error=True)
    assert 'Record layout check FAILED' in stopped and "EXEC sp_rename N'dbo.PROPERTY.CondoUnitNullFlag', N'CondoUnitInd', N'COLUMN';" in stopped, stopped[-3000:]
    assert sql(up16, old_shape + ' SELECT COUNT(*) FROM dbo.AuditLog;') == before
    stopped = sql(up16, REPORT, error=True)
    assert 'was renamed CondoUnitInd' in stopped and '1. Totals' not in stopped, stopped[-2000:]
    rename_flag(up16, 'CondoUnitNullFlag', 'CondoUnitInd')
    out = load(up16)
    assert metric(out, 'Properties converted to Condo (unit number now present)') == 0, out[-3000:]
    assert metric(out, 'Existing Condos converted to Property (no unit numbers)') == 0, out[-3000:]
    assert {a: root(up16, a) for a in r16} == r16 and {a: root(up16, a) for a in held} == held
    # 8006's flag is cleared (MA account); 8051 / 8052 lose the flag and take the MA type.
    flag_changes16 = metric(out, 'Flag set or cleared, or UNKNWN type set from MA, on existing Properties')
    # 8007: R16 linked it to Condo 08000007 itself (review). 8008: R16's flagged Property stays
    # (loaded before; not moved to C000808, LOADED_ELSEWHERE; no MA type at a C Number address).
    expected16 = EXPECTED | {'8007': 'Condo|Condo|-|-', '8008': 'Property|Property|1|-'}
    assert placed(up16) == expected16, {k: (v, expected16[k]) for k, v in placed(up16).items() if v != expected16[k]}
    assert types(up16) == TYPES, types(up16)
    assert review(up16) == HELD_REVIEW, review(up16)
    assert '|LOADED_ELSEWHERE|' in out
    skip = "'08000008','C000808'," + HELD_SKIP
    a, b = sql(up16, SHAPE.format(skip=skip)), sql(fresh, SHAPE.format(skip=skip))
    assert a == b, '\n'.join(__import__('difflib').unified_diff(a.splitlines(), b.splitlines(), lineterm=''))
    assert ma_place(up16, "'00031023','08100005'") == ma_place(fresh, "'00031023','08100005'")
    again = load(up16)
    assert re.search(r'^Row audit entries written +: 0$', again, re.M) and metric(again, 'Review_Q inserted') == 0, again[-1500:]
    print(f'PASS: an R16-loaded database (old column name) stops in the layout check with the sp_rename fix; after it, '
          f'gives the same result as a fresh load ({len(b.splitlines())} roots compared; {flag_changes16} flags/types updated; '
          f'the C Number row loaded earlier stays; 3 accounts to review); rerun idempotent', flush=True)

    # R19 over an R17-loaded database, after the column rename: the MA Condos without unit numbers
    # (08000006, 08000009) convert in place, 8051 / 8052 take the MA type (flag cleared), the accounts
    # with a numbered and a blank Unit go to review; every other value is kept.
    up17 = build_old_name('CondoNullUp17')
    load(up17, R17)
    r17 = {a: root(up17, a) for a in ('08000006', '08000009')}
    held = {a: root(up17, a) for a in HELD}
    flags = ("SELECT u.AccountNumber + '|' + ISNULL(CONVERT(VARCHAR(1), p.{col}), '-') + '|' + pt.PropertyTypeCode FROM dbo.PROPERTY p "
             "JOIN dbo.UPR u ON u.UPRID = p.UPRID JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeID = p.PropertyTypeID ORDER BY 1;")
    flags17 = set(sql(up17, flags.format(col='CondoUnitNullFlag')).splitlines())
    rename_flag(up17, 'CondoUnitNullFlag', 'CondoUnitInd')
    out = load(up17)
    assert 'UPR MAIN LOADER 2026-12-10 R19' in out, out[-1500:]
    assert metric(out, 'Existing Condos converted to Property (no unit numbers)') == 2, out[-3000:]
    for account, was in r17.items():
        assert root(up17, account) == [was[0].replace('Condo', 'Property')], (account, was, root(up17, account))
    assert {a: root(up17, a) for a in held} == held
    assert metric(out, 'Flag set or cleared, or UNKNWN type set from MA, on existing Properties') == 2, out[-3000:]
    flags19 = set(sql(up17, flags.format(col='CondoUnitInd')).splitlines())
    assert (sorted(flags17 - flags19), sorted(flags19 - flags17)) == (
        ['08100051|1|UNKNWN', '08100052|1|UNKNWN'],
        ['08000006|0|CONDO', '08000009|0|CONDO', '08100051|0|SF', '08100052|0|CONDO']), (flags17 - flags19, flags19 - flags17)
    expected17 = EXPECTED | {'8007': 'Unit|Condo|-|-'}
    assert placed(up17) == expected17, {k: (v, expected17[k]) for k, v in placed(up17).items() if v != expected17[k]}
    assert review(up17) == HELD_REVIEW, review(up17)
    assert sql(up17, SHAPE.format(skip=HELD_SKIP)) == sql(fresh, SHAPE.format(skip=HELD_SKIP))
    again = load(up17)
    assert re.search(r'^Row audit entries written +: 0$', again, re.M) and metric(again, 'Review_Q inserted') == 0, again[-1500:]
    print('PASS: an R17-loaded database, after the column rename, converts the MA Condos without unit numbers in place, '
          'takes the MA type for 8051 / 8052, sends 3 accounts to review; otherwise the same as a fresh R19 load; rerun idempotent', flush=True)

    # MA change Complex -> single address: one review entry, never a duplicate root per run.
    sql(fresh, "DELETE dbo.MAIncomingTableX1 WHERE Account = '00272531' AND StreetNumber <> '100';")
    out = load(fresh)
    assert metric(out, 'Other parent-type changes sent to review') == 1 and len(root(fresh, '00272531')) == 1, root(fresh, '00272531')
    again = load(fresh)
    assert len(root(fresh, '00272531')) == 1 and re.search(r'^Row audit entries written +: 0$', again, re.M), again[-1500:]
    print('PASS: a parent-type change of loaded MA records goes to review once; reruns add no duplicate roots', flush=True)

    # SEARCH-002 guard (rewritten for speed): both cases must still stop the load.
    for change, undo in (
            ("UPDATE dbo.UPR SET AccountNumber = '0800-0005' WHERE AccountNumber = '08000005';",
             "UPDATE dbo.UPR SET AccountNumber = '08000005' WHERE AccountNumber = '0800-0005';"),
            ("UPDATE dbo.SDATIncomingTableX1 SET AccountNumber = '108000002' WHERE RealPropertyTaxInformationID = 8002;",
             "UPDATE dbo.SDATIncomingTableX1 SET AccountNumber = '08000002' WHERE RealPropertyTaxInformationID = 8002;")):
        sql(fresh, change)
        stopped = sql(fresh, t.LOADER.replace('UPRXDB_TEST', fresh), error=True)
        assert 'Existing source links use a truncated account' in stopped, stopped[-800:]
        sql(fresh, undo)
    assert re.search(r'^Row audit entries written +: 0$', load(fresh), re.M)
    print('PASS: truncated / formatted account guard still stops the load before any change', flush=True)
finally:
    for database in t.CREATED:
        sql('master', f"ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [{database}];")
