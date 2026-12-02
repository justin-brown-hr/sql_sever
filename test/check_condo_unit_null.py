#!/usr/bin/env python3
"""R16 (SQL Server): SDAT condo records without CondoUnit are flagged Properties, every
Condo has unit numbers, later SDAT/MA changes and an R15-loaded database convert in
place, and the R15 StreetSuffix regressions stay fixed. CONTAINER defaults to uprtest."""
import re
import types
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
src = (ROOT / 'test/check_cnumber_buildings.py').read_text()
t = types.ModuleType('t')
t.__file__ = str(ROOT / 'test/check_cnumber_buildings.py')
exec(compile(src[:src.index('\ntry:\n    # 1. Fresh')], 'cnb', 'exec'), t.__dict__)
sql, load = t.sql, t.load
with zipfile.ZipFile(ROOT / 'UPR_Main_Loader_2026-11-19_R15.zip') as z:
    R15 = z.read('load_upr_master_2026-11-19_R15.sql').decode('utf-8-sig')
REPORT = (ROOT / 'scripts/report_condo_unit_null_flag.sql').read_text()

FIXTURE = """
IF COL_LENGTH(N'dbo.MAIncomingTableX1', N'StreetSuffix') IS NULL ALTER TABLE dbo.MAIncomingTableX1 ADD StreetSuffix NVARCHAR(10) NULL;
GO
INSERT dbo.MAIncomingTableX1(MasterAddressID,Account,StreetNumber,StreetSuffix,StreetName,StreetType,Unit,City,ZipCode,LUCategory) VALUES
(800001,'08000005','5',NULL,'RULE','CT',NULL,'TEST CITY','20850','Single Family Detached'),
(800002,'08000006','6',NULL,'RULE','CT',NULL,'TEST CITY','20850','Condominium'),
(800003,'08000007','7',NULL,'RULE','CT','71','TEST CITY','20850','Condominium'),
(800004,'C000808','8',NULL,'RULE','CT','1','TEST CITY','20850','Multi-Family'),
(800005,'C000808','18',NULL,'RULE','CT','2','TEST CITY','20850','Multi-Family'),
(800011,'C000701','500','A','SUFFIX','CT','1','TEST CITY','20850','Multi-Family'),
(800012,'C000701','500','B','SUFFIX','CT','2','TEST CITY','20850','Multi-Family'),
(800013,'C000701','502',NULL,'SUFFIX','CT','3','TEST CITY','20850','Multi-Family'),
(800021,'00700011','600','A','SOLE','CT',NULL,'TEST CITY','20850','Multi-Family'),
(800022,'00700011','600','B','SOLE','CT',NULL,'TEST CITY','20850','Multi-Family'),
(800031,'00700021','822','A','ALLSUF','PIKE','A','TEST CITY','20850','Retail'),
(800032,'00700021','822','B','ALLSUF','PIKE','B','TEST CITY','20850','Retail');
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
(8031,'00700021',NULL,'OWNER RETAIL',NULL,1,'822','ALLSUF','PIKE','TEST CITY','MD','20850',NULL);
"""
PLACE = """SELECT CONVERT(VARCHAR(20), v.id) + '|' + ISNULL(et.Description, '-') + '|' + ISNULL(rt.Description, '-') + '|'
 + ISNULL(CONVERT(VARCHAR(1), p.CondoUnitNullFlag), '-') + '|' + ISNULL(un.UnitNumber, '-')
FROM (VALUES {ids}) v(id)
LEFT JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = 'KDAT' AND x.IdentifierType = 'SOURCE_RECORD_ID' AND x.IdentifierValue = CONVERT(VARCHAR(20), v.id)
LEFT JOIN dbo.UPR u ON u.UPRID = x.UPRID LEFT JOIN dbo.REF_ENTITYTYPE et ON et.EntityTypeID = u.EntityTypeID
OUTER APPLY (SELECT TOP 1 r.UPRID, r.EntityTypeID FROM dbo.UPR_CLOSURE c JOIN dbo.UPR r ON r.UPRID = c.AncestorUPRID
  WHERE c.DescendantUPRID = u.UPRID AND r.ParentUPRID IS NULL) root
LEFT JOIN dbo.REF_ENTITYTYPE rt ON rt.EntityTypeID = root.EntityTypeID
LEFT JOIN dbo.PROPERTY p ON p.UPRID = root.UPRID LEFT JOIN dbo.UNIT un ON un.UPRID = u.UPRID ORDER BY v.id;"""
IDS = (8001, 8002, 8003, 8005, 8006, 8007, 8008, 8011, 8012, 8021, 8031, 8041, 8042)


def placed(db, ids=IDS):
    return dict(x.split('|', 1) for x in sql(db, PLACE.format(ids=','.join(f'({i})' for i in ids))).splitlines())


def metric(output, name):
    return int(re.search(rf'^\d+\|[^|]+\| *{re.escape(name)}\|(\d+)$', output, re.M)[1])


def root(db, account):
    return sql(db, f"SELECT CONVERT(VARCHAR(20), u.UPRID) + '|' + e.Description FROM dbo.UPR u JOIN dbo.REF_ENTITYTYPE e "
               f"ON e.EntityTypeID = u.EntityTypeID WHERE u.ParentUPRID IS NULL AND u.AccountNumber = '{account}' ORDER BY u.UPRID;").splitlines()


def condo_ok(db):
    return sql(db, "SELECT COUNT(*) FROM dbo.CONDO c WHERE NOT EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE cl JOIN dbo.UNIT un "
               "ON un.UPRID = cl.DescendantUPRID WHERE cl.AncestorUPRID = c.UPRID AND un.UnitNumber IS NOT NULL); "
               "SELECT COUNT(*) FROM dbo.CONDO c JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = c.UPRID "
               "JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID WHERE un.UnitNumber IS NULL;").splitlines()


def build(label):
    db = t.new_database(label)
    t.client_layout(db)
    sql(db, FIXTURE)
    return db


EXPECTED = {
    '8001': 'Unit|Condo|-|101', '8002': 'Property|Property|1|-', '8003': 'Property|Property|1|-',
    '8005': 'Property|Property|0|-', '8006': 'Property|Property|1|-', '8007': 'Condo|Condo|-|-',
    '8008': 'Property|Property|1|-', '8011': 'Unit|Complex|-|101', '8012': 'Unit|Complex|-|102',
    '8021': 'Unit|Property|0|-', '8031': 'Property|Property|0|-', '8041': 'Unit|Condo|-|401', '8042': 'Property|Property|1|-'}
try:
    db = build('CondoNull')
    out = load(db)
    assert 'UPR MAIN LOADER 2026-12-01 R16' in out and 'Record layout check passed.' in out
    assert placed(db) == EXPECTED, {k: (v, EXPECTED[k]) for k, v in placed(db).items() if v != EXPECTED[k]}
    assert condo_ok(db) == ['0', '0'], condo_ok(db)
    row = sql(db, "SELECT p.OwnerName, p.Parcel, pt.PropertyTypeCode, a.NormalizedAddress, (SELECT COUNT(*) FROM dbo.UPR b WHERE b.ParentUPRID = u.UPRID), "
              "(SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UNIT n ON n.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = u.UPRID) "
              "FROM dbo.UPR u JOIN dbo.PROPERTY p ON p.UPRID = u.UPRID JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeID = p.PropertyTypeID "
              "JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = u.UPRID AND ua.PrimaryInd = 1 JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID WHERE u.AccountNumber = '08000002';")
    assert row == 'OWNER 2|P2|UNKNWN|2 RULE CT TEST CITY 20850|1|0', row
    print('PASS: SDAT condo records without CondoUnit are flagged Properties (Property -> Building); Condos all have unit numbers', flush=True)

    flagged = int(sql(db, 'SELECT COUNT(*) FROM dbo.PROPERTY WHERE CondoUnitNullFlag = 1;'))
    assert sql(db, 'SELECT COUNT(*) FROM dbo.PROPERTY WHERE CondoUnitNullFlag IS NULL;') == '0'
    total, with_unit = (int(x) for x in sql(db, "SELECT COUNT(*) FROM dbo.SDATIncomingTableX1; SELECT COUNT(*) FROM dbo.SDATIncomingTableX1 "
                        "WHERE NULLIF(NULLIF(LTRIM(RTRIM(CondoUnit)), ''), 'NULL') IS NOT NULL;").splitlines())
    none = metric(out, 'SDAT rows without a CondoUnit')
    parts = [metric(out, 'of these: ' + x) for x in ('rejected to Review_Q', 'account in MA, follow MA (not flagged)', 'SDAT condo records, loaded as flagged Property')]
    assert metric(out, 'SDAT rows with a CondoUnit') == with_unit and with_unit + none == total and sum(parts) == none, (total, with_unit, none, parts)
    assert metric(out, 'Flagged Properties in database') == metric(out, 'Flagged Properties touched by this run') == flagged
    assert metric(out, 'Condos without a numbered Unit (expected 0)') == metric(out, 'Condo Units without a unit number (expected 0)') == 0
    zips = sum(int(x) for x in re.findall(r'^CondoUnitNullFlag = 1\|ZIP / City\|[^|]*\|(\d+)$', out, re.M))
    assert zips == parts[2], (zips, parts)
    report = sql(db, REPORT)
    assert re.search(rf'^1\. Totals\|\d+\|{flagged}\|', report, re.M), report[:500]
    assert sum(int(x) for x in re.findall(r'^2\. By ZIP / City\|.*\|(\d+)$', report, re.M)) == flagged
    print('PASS: statistics reconcile (rows with/without CondoUnit, review, MA, flagged) and the standalone report agrees', flush=True)

    rerun = load(db)
    assert placed(db) == EXPECTED and metric(rerun, 'Flag set or cleared on existing Properties') == 0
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
    assert metric(out, 'Flagged Properties converted to Condo') == 1 and metric(out, 'Type changes sent to review') == 1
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

    # A database R15 already loaded, upgraded by R16, must equal a fresh R16 load.
    up, fresh = build('CondoNullUp'), build('CondoNullFresh')
    load(up, R15)
    # R15 regressions (suffix) need fresh trees; compare the CondoUnit rule on the other accounts.
    old_roots = {a: root(up, a) for a in ('08000002', '08000003', '08000008')}
    out = load(up)
    load(fresh)
    assert metric(out, 'Existing Condos converted to flagged Property') >= 3
    for account, was in old_roots.items():
        assert root(up, account) == [was[0].replace('Condo', 'Property')], (account, was, root(up, account))
    keep = [i for i in IDS if i not in (8011, 8012, 8021, 8031, 8041, 8042)]
    # Loaded before the column existed: ordinary Properties keep flag NULL. A blank Unit R15
    # put under an MA Condo that has numbered Units is not deleted, but the check lists it.
    expected = {str(i): EXPECTED[str(i)] for i in keep} | {'8005': 'Property|Property|-|-', '8007': 'Unit|Condo|-|-'}
    assert placed(up, keep) == expected, placed(up, keep)
    assert metric(out, 'Condo Units without a unit number (expected 0)') >= 1 and 'Condo without unit number|' in out
    shape = """SELECT r.AccountNumber + '|' + e.Description + '|' + CONVERT(VARCHAR(1), ISNULL(p.CondoUnitNullFlag, 0)) + '|' + ISNULL(p.OwnerName, '-') + '|' + ISNULL(p.Parcel, '-')
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UPR_ADDRESS a ON a.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.UPR_CONTACT a ON a.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
 + '|' + CONVERT(VARCHAR(5), (SELECT COUNT(*) FROM dbo.UPR_CLOSURE c JOIN dbo.EXTERNAL_IDENTIFIER_XREF a ON a.UPRID = c.DescendantUPRID WHERE c.AncestorUPRID = r.UPRID))
FROM dbo.UPR r JOIN dbo.REF_ENTITYTYPE e ON e.EntityTypeID = r.EntityTypeID LEFT JOIN dbo.PROPERTY p ON p.UPRID = r.UPRID
WHERE r.ParentUPRID IS NULL AND EXISTS (SELECT 1 FROM dbo.SDATIncomingTableX1 s WHERE dbo.fn_UPR_NormalizeSDATAccount(s.AccountNumber) = r.AccountNumber
  AND NULLIF(NULLIF(s.CondoUnit, ''), 'NULL') IS NULL) AND r.AccountNumber NOT IN ('08000004', '08000007', '00700011', '00700021') ORDER BY 1;"""
    a, b = sql(up, shape), sql(fresh, shape)
    assert a == b, '\n'.join(__import__('difflib').unified_diff(a.splitlines(), b.splitlines(), lineterm=''))
    again = load(up)
    assert re.search(r'^Row audit entries written +: 0$', again, re.M), again[-1500:]
    print(f'PASS: an R15-loaded database converts in place to the same result as a fresh load ({len(b.splitlines())} roots compared); rerun idempotent', flush=True)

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
