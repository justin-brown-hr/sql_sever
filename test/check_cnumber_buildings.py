#!/usr/bin/env python3
"""SQL Server regression for the R11 C Number rule on the client record layout.

The schema is ddl/03_new_upr_schema.sql (client layout of 2026-11-06). Runs only
in disposable databases in the existing test container (CONTAINER=uprtest):
  1. C Number fixture on a fresh client-layout database: hierarchy, record
     metadata, no N/A unit numbers, client closure indexes reused, unchanged
     rerun, earlier N/A values cleared, client read scripts.
     An SDAT row without CondoUnit at a C Number Building address is a Unit without
     unit number and is not flagged (client, 2026-12-03: the similar MA record's C
     Number grouping decides).
  2. SDAT condos loaded before their C Number arrived: LOADED_ELSEWHERE, not moved
     (a flagged Property stays one).
  3. Differential: the standard hostile seed (no C Numbers) loaded by delivered R15
     and by the current loader must produce the same hierarchy, except SDAT-only
     accounts without CondoUnit (flagged Properties since R16). R15 is read from git
     (commit ead1c6c = UPR_Main_Loader_2026-11-19_R15.zip); on this seed it gave the
     same results as delivered R10, whose ZIP was the baseline until it was removed.
  4. The loader on the November 3 (R12) layout stops in the layout check.
"""
import os
import re
import subprocess
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONTAINER = os.environ.get('CONTAINER', 'uprtest')
LOADER = Path(os.environ.get('UPR_LOADER', ROOT / 'scripts/load_upr_master.sql')).read_text()


def git_loader(commit):
    """A delivered loader as committed (the release ZIPs are not kept in the folder)."""
    return subprocess.run(['git', '-C', str(ROOT), 'show', f'{commit}:scripts/load_upr_master.sql'],
                          check=True, capture_output=True, text=True).stdout


R15 = git_loader('ead1c6c')   # delivered 2026-11-19 R15
R16 = git_loader('850c41f')   # delivered 2026-12-01 R16
CREATED = []


def sql(database, text, error=False):
    result = subprocess.run(
        ['docker', 'exec', '-i', CONTAINER, 'bash', '-lc',
         'exec /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa '
         '-P "$MSSQL_SA_PASSWORD" -C -b -W -s "|" -h -1 -w 65535'],
        input=f'USE [{database}];\nGO\nSET QUOTED_IDENTIFIER ON; SET NOCOUNT ON;\n' + text,
        text=True, capture_output=True)
    output = result.stdout + result.stderr
    if (result.returncode != 0) != error:
        raise AssertionError(output[-7000:])
    return '\n'.join(x for x in output.splitlines()
                     if x.strip() and not x.startswith('Changed database context to'))


def new_database(label):
    database = f'UPR_{label}_IT_' + uuid.uuid4().hex
    subprocess.run(['docker', 'exec', CONTAINER, 'bash', '-lc',
                    'exec /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa '
                    f'-P "$MSSQL_SA_PASSWORD" -C -b -Q "CREATE DATABASE [{database}];"'],
                   check=True, capture_output=True, text=True)
    CREATED.append(database)
    return database


# November 2026 client record layout (new name, earlier name).
RENAMES = [('UpdateDate', 'UpdatedDate'), ('PrimaryInd', 'IsPrimary'), ('LastUpdateUserID', 'LastUpdatedUserID'),
           ('LastUpdateDate', 'LastUpdatedDate'), ('CreationDate', 'CreatedDate'), ('ActiveInd', 'IsActive')]


def earlier_names(text):
    """Earlier names for the fixture-owned audit dictionary only."""
    for new, old in RENAMES:
        text = re.sub(r'\b%s\b' % new, old, text)
    return text


def rename_to_november(database):
    """What the client did: rename existing columns in place with sp_rename.
    CHECK constraints on renamed columns block sp_rename; recreate them after."""
    checks = [line.split('|', 2) for line in sql(database, """
SELECT OBJECT_NAME(k.parent_object_id), k.name, k.[definition] FROM sys.check_constraints k
WHERE """ + ' OR '.join(f"k.[definition] LIKE N'%{old}%'" for _, old in RENAMES) + ";").splitlines()]
    for table, name, _ in checks:
        sql(database, f'ALTER TABLE dbo.{table} DROP CONSTRAINT {name};')
    sql(database, """
DROP INDEX UX_UPR_ADDRESS_Primary ON dbo.UPR_ADDRESS;
DECLARE @t SYSNAME, @c SYSNAME, @n SYSNAME, @path NVARCHAR(400);
DECLARE r CURSOR LOCAL FAST_FORWARD FOR
    SELECT t.name, c.name, v.NewName FROM sys.tables t JOIN sys.columns c ON c.object_id = t.object_id
    JOIN (VALUES """ + ','.join(f"(N'{old}',N'{new}')" for new, old in RENAMES) + """) v(OldName, NewName)
        ON v.OldName = c.name
    WHERE t.schema_id = SCHEMA_ID(N'dbo');
OPEN r; FETCH NEXT FROM r INTO @t, @c, @n;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @path = N'dbo.' + @t + N'.' + @c;
    EXEC sys.sp_rename @path, @n, N'COLUMN';
    FETCH NEXT FROM r INTO @t, @c, @n;
END;
CLOSE r; DEALLOCATE r;
GO
CREATE UNIQUE INDEX UX_UPR_ADDRESS_Primary ON dbo.UPR_ADDRESS (UPRID) WHERE PrimaryInd = 1;
""")
    for table, name, definition in checks:
        renamed = definition
        for new_name, old_name in RENAMES:
            renamed = re.sub(r'\b%s\b' % old_name, new_name, renamed)
        sql(database, f'ALTER TABLE dbo.{table} ADD CONSTRAINT {name} CHECK {renamed};')


# Project DDL as committed before the November 2026 renames (the earlier layout).
EARLIER_DDL = subprocess.run(['git', '-C', str(ROOT), 'show', '1e77e58:ddl/03_new_upr_schema.sql'],
                             check=True, capture_output=True, text=True).stdout


def client_layout(database, earlier=False):
    """Hostile seed + schema: the client layout, or (earlier=True) the project DDL
    of commit 1e77e58 reduced to the client's October audit layout."""
    sql(database, (ROOT / 'test/local_it_setup.sql').read_text().replace('UPRXDB_TEST', database))
    if not earlier:
        sql(database, (ROOT / 'ddl/03_new_upr_schema.sql').read_text().replace('UPRXDB_TEST', database))
        sql(database, """IF COL_LENGTH(N'dbo.SDATIncomingTableX1', N'CondoUnit') IS NULL
    ALTER TABLE dbo.SDATIncomingTableX1 ADD CondoUnit NVARCHAR(50) NULL;""")
        return
    sql(database, EARLIER_DDL.replace('UPRXDB_TEST', database))
    sql(database, earlier_names("""
DROP VIEW dbo.AUDIT_LOG;
DROP TABLE dbo.AUDIT_LOG_CONTEXT;
DROP TABLE dbo.UPR_LOAD_RUN;
DROP TABLE dbo.AUDIT_ENTITY_RECORD;
DROP TABLE dbo.UPR_CONDO_LEGACY;
DROP TABLE dbo.AuditLog;
GO
CREATE TABLE dbo.AuditLog(
    AuditID INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_AuditLog PRIMARY KEY CLUSTERED,
    UPRID BIGINT NULL,
    EntityNameID INT NOT NULL,
    EntityRecordID BIGINT NOT NULL,
    OperationType VARCHAR(20) NOT NULL,
    ChangedBy VARCHAR(100) NOT NULL,
    ChangedDate DATETIME2(3) NOT NULL CONSTRAINT DF_AuditLog_ChangedDate DEFAULT(SYSDATETIME()),
    OldValues VARCHAR(MAX) NULL,
    NewValue VARCHAR(MAX) NULL);
GO
/* Manually numbered dictionary: delivered R10 cannot compile against an
   IDENTITY EntityID (Msg 8102), and the client runs R10 successfully. */
DROP TABLE dbo.REF_ENTITY_IDENTIFICATION;
CREATE TABLE dbo.REF_ENTITY_IDENTIFICATION(
    EntityID INT NOT NULL CONSTRAINT PK_REF_ENTITY_IDENTIFICATION PRIMARY KEY,
    EntityName VARCHAR(100) NOT NULL CONSTRAINT UQ_REF_ENTITY_IDENTIFICATION_Name UNIQUE,
    EntityDescription VARCHAR(250) NULL,
    ActiveInd BIT NOT NULL DEFAULT (1),
    CreationDate DATETIME2 NOT NULL DEFAULT (SYSUTCDATETIME()),
    CreatedBy VARCHAR(100) NOT NULL DEFAULT (ORIGINAL_LOGIN()));
GO
INSERT dbo.REF_ENTITY_IDENTIFICATION(EntityID, EntityName) VALUES(1, 'UPR');
IF COL_LENGTH(N'dbo.SDATIncomingTableX1', N'CondoUnit') IS NULL
    ALTER TABLE dbo.SDATIncomingTableX1 ADD CondoUnit NVARCHAR(50) NULL;
"""))


def cnumber_fixture(database):
    sql(database, """
INSERT dbo.MAIncomingTableX1
 (MasterAddressID, Account, StreetNumber, StreetName, StreetType, Unit, City, ZipCode, LUCategory, XCoordinate, YCoordinate)
VALUES
 /* A: C Number Complex, two street addresses, leading zero + City variant */
 (9501,'C000901','2310','COLSTON','Drive','101','SILVER SPRING','20910','Multi-Family',100,200),
 (9502,'C000901','2310','COLSTON','DR','102','SILVER SPRING','20910','Multi-Family',100,200),
 (9503,'C000901','02310','COLSTON','DR','103',NULL,'20910','Multi-Family',NULL,NULL),
 (9504,'C000901','2312','COLSTON','DR','201','SILVER SPRING','20910','Multi-Family',100,200),
 /* B: one address also used by another MA account */
 (9511,'C000902','500','SHARED','WAY',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 (9512,'C000902','502','SHARED','WAY',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 (9513,'00259001','500','SHARED','WAY',NULL,'TEST CITY','20850','Office',NULL,NULL),
 /* C: two C Numbers share one street address */
 (9521,'C000903','700','TWIN','CT',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 (9522,'C000903','702','TWIN','CT',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 (9523,'C000904','700','TWIN','CT',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 (9524,'C000904','704','TWIN','CT',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 /* D: one street address in two ZIP codes */
 (9531,'C000905','900','ZIP','RD',NULL,'TEST CITY','20910','Multi-Family',NULL,NULL),
 (9532,'C000905','900','ZIP','RD',NULL,'TEST CITY','20911','Multi-Family',NULL,NULL),
 (9533,'C000905','902','ZIP','RD',NULL,'TEST CITY','20910','Multi-Family',NULL,NULL),
 /* E: single-address C Number stays Property -> Building */
 (9541,'C000906','1000','SOLO','LN',NULL,'TEST CITY','20850','Multi-Family',NULL,NULL),
 /* F: C Number without MultiFamily is not a candidate */
 (9551,'C000907','1100','OFFICE','PL',NULL,'TEST CITY','20850','Office',NULL,NULL);
INSERT dbo.SDATIncomingTableX1
 (RealPropertyTaxInformationID, AccountNumber, PremisesNumber, PremisesStreetName, PremisesStreetType,
  PremisesCity, PremisesState, PremisesZipCode, Parcel, Owner, CondoUnit)
VALUES
 (9601,'7000001','02310','COLSTON','DR','SILVER SPRING','MD','20910','P-A','OWNER A','101'),
 (9602,'07000002','2310','COLSTON','DRIVE','SILVER SPRING','MD','209101234','P-B','OWNER B','104'),
 (9603,'07000003',N'2312'+NCHAR(160),'COLSTON','DR','SILVER SPRING','MD','20910','P-C','OWNER C','202'),
 (9604,'07000004','2310','COLSTON','DR','SILVER SPRING','MD','20910','P-D','OWNER D',NULL),
 (9605,'07000005','2310','COLSTON','DR','SILVER SPRING','MD','20999','P-E','OWNER E','105'),
 (9606,'07000006','500','SHARED','WAY','TEST CITY','MD','20850',NULL,'OWNER F','1'),
 (9607,'07000007','502','SHARED','WAY','TEST CITY','MD','20850',NULL,'OWNER G','2'),
 (9608,'07000008','700','TWIN','CT','TEST CITY','MD','20850',NULL,'OWNER H','5'),
 (9609,'07000009','900','ZIP','RD','TEST CITY','MD','20910',NULL,'OWNER I','X'),
 (9610,'07000010','1000','SOLO','LN','TEST CITY','MD','20850',NULL,'OWNER S','A'),
 (9611,'07000011','1100','OFFICE','PL','TEST CITY','MD','20850',NULL,'OWNER O','1'),
 /* No CondoUnit at a validated Building whose only MA row has no unit number either */
 (9612,'07000012','702','TWIN','CT','TEST CITY','MD','20850','P-L','OWNER L',NULL);
""")


def load(database, loader=None):
    return sql(database, (loader or LOADER).replace('UPRXDB_TEST', database))


def roots(database, account):
    return sql(database, "SELECT e.Description FROM dbo.UPR u JOIN dbo.REF_ENTITYTYPE e "
               f"ON e.EntityTypeID = u.EntityTypeID WHERE u.AccountNumber = '{account}' "
               "AND u.ParentUPRID IS NULL ORDER BY e.Description;").splitlines()


SNAPSHOT = """
WITH n AS (
    SELECT u.UPRID, u.ParentUPRID,
        Label = CONCAT(e.Description, ':', ISNULL(u.AccountNumber, '-'), ':',
            ISNULL(a.NormalizedAddress, '-'), ':', ISNULL(un.UnitNumber, '-'))
    FROM dbo.UPR u JOIN dbo.REF_ENTITYTYPE e ON e.EntityTypeID = u.EntityTypeID
    LEFT JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = u.UPRID AND ua.PrimaryInd = 1
    LEFT JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID
    LEFT JOIN dbo.UNIT un ON un.UPRID = u.UPRID),
p AS (
    SELECT UPRID, CAST(Label AS NVARCHAR(MAX)) AS Path FROM n WHERE ParentUPRID IS NULL
    UNION ALL
    SELECT n.UPRID, p.Path + N' > ' + n.Label FROM n JOIN p ON n.ParentUPRID = p.UPRID)
SELECT 'NODE', p.Path, '', '' FROM p
UNION ALL
SELECT 'XREF', p.Path, x.SourceSystem + ':' + x.IdentifierType, x.IdentifierValue
FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN p ON p.UPRID = x.UPRID
UNION ALL
SELECT 'OWNER', p.Path, ISNULL(c.OrganizationName, '<NULL>'), ''
FROM dbo.UPR_CONTACT uc JOIN dbo.CONTACT c ON c.ContactID = uc.ContactID JOIN p ON p.UPRID = uc.UPRID
UNION ALL
SELECT 'ADDRESS', p.Path, CONCAT(a.StreetNumber, '|', a.StreetName, '|', a.StreetType, '|', a.City, '|',
    a.State, '|', a.ZipCode), CONCAT(a.XCoordinate, ',', a.YCoordinate)
FROM dbo.UPR_ADDRESS ua JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID JOIN p ON p.UPRID = ua.UPRID
UNION ALL
SELECT 'LEVEL', pa.Path, pd.Path, CONVERT(VARCHAR(10), cl.[Level])
FROM dbo.UPR_CLOSURE cl JOIN p pa ON pa.UPRID = cl.AncestorUPRID JOIN p pd ON pd.UPRID = cl.DescendantUPRID
UNION ALL
SELECT 'REVIEW', ISNULL(q.SDAT_AccountNumber, '-') + '/' + ISNULL(q.MA_Account, '-'), q.ReasonForNoMatch,
    ISNULL(q.SDAT_NormalizedIncomingAddress, '') + ISNULL(q.MA_NormalizedIncomingAddress, '')
FROM dbo.UPRMATCHREVIEW_Q q
ORDER BY 1, 2, 3, 4
OPTION (MAXRECURSION 100);
"""


def check(database, condition, message):
    sql(database, f"IF NOT ({condition}) THROW 51200, '{message}', 1;")


def unit_under(account):
    return ("SELECT un.UnitNumber, u.AccountNumber, a.NormalizedAddress FROM dbo.UNIT un "
            "JOIN dbo.UPR u ON u.UPRID = un.UPRID JOIN dbo.UPR b ON b.UPRID = u.ParentUPRID "
            "JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = b.UPRID AND ua.PrimaryInd = 1 "
            "JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID "
            f"JOIN dbo.UPR r ON r.UPRID = b.ParentUPRID AND r.AccountNumber = '{account}'")


def owners(database, unit_account):
    return sql(database, "SELECT c.OrganizationName FROM dbo.UPR u JOIN dbo.UPR_CONTACT uc ON uc.UPRID = u.UPRID "
               "JOIN dbo.CONTACT c ON c.ContactID = uc.ContactID "
               f"WHERE u.AccountNumber = '{unit_account}' AND c.OrganizationName IS NOT NULL;").splitlines()


try:
    # 1. Fresh client-layout database with the C Number fixture.
    db = new_database('CNumber')
    client_layout(db)
    cnumber_fixture(db)
    output = load(db)
    assert 'UPR MAIN LOADER 2026-12-10 R19' in output and 'Record layout check passed.' in output and 'C Number: groups=' in output, output[-3000:]
    run_id = re.search(r'Audit RunID: ([0-9a-fA-F-]{36})', output)[1]
    audit = sql(db, (ROOT / 'scripts/check_upr_audit_result.sql').read_text().replace(
        'DECLARE @RunID UNIQUEIDENTIFIER=NULL;', f"DECLARE @RunID UNIQUEIDENTIFIER='{run_id}';"))
    assert 'PASS' in audit and 'FAIL:' not in audit, audit
    for outcome in ('SHARED_WITH_OTHER_ACCOUNT', 'ZIP_CONFLICT', 'VALIDATED',
                    'AMBIGUOUS_BUILDING', 'BUILDING_NOT_VALIDATED'):
        assert f'|{outcome}|' in output, outcome
    assert '|NO_CONDO_UNIT|' not in output
    assert re.search(r'^\d+\|CondoUnit\|\s*of these: account not in MA, at a C Number Building address: Unit, not flagged\|2$',
                     output, re.M), output[-4000:]

    assert roots(db, 'C000901') == ['Complex'], roots(db, 'C000901')
    units = sql(db, unit_under('C000901') + ' ORDER BY a.NormalizedAddress, un.UnitNumber;').splitlines()
    assert units == [
        'NULL|07000004|2310 COLSTON DR SILVER SPRING 20910',
        '101|07000001|2310 COLSTON DR SILVER SPRING 20910',
        '102|NULL|2310 COLSTON DR SILVER SPRING 20910',
        '103|NULL|2310 COLSTON DR SILVER SPRING 20910',
        '104|07000002|2310 COLSTON DR SILVER SPRING 20910',
        '201|NULL|2312 COLSTON DR SILVER SPRING 20910',
        '202|07000003|2312 COLSTON DR SILVER SPRING 20910'], units
    print('PASS: C Number Complex has one Building per street address; SDAT condo rows are its Units', flush=True)
    assert sql(db, "SELECT a.StreetNumber, a.City, a.ZipCode FROM dbo.ADDRESS a "
               "JOIN dbo.UPR_ADDRESS ua ON ua.AddressID = a.AddressID JOIN dbo.UPR b ON b.UPRID = ua.UPRID "
               "JOIN dbo.UPR r ON r.UPRID = b.ParentUPRID AND r.AccountNumber = 'C000901' "
               "WHERE a.NormalizedAddress = '2310 COLSTON DR SILVER SPRING 20910';") == '2310|SILVER SPRING|20910'
    print('PASS: leading zero, City variant and non-breaking space normalized; MA address kept', flush=True)

    for account in ('07000001', '07000002', '07000003', '07000004', '07000007', '07000010'):
        assert roots(db, account) == [], (account, roots(db, account))
    for account in ('07000005', '07000006', '07000008', '07000009', '07000011'):
        assert roots(db, account) == ['Condo'], (account, roots(db, account))
    # SDAT account not in MA, no CondoUnit, at a validated C Number Building address: the C
    # Number grouping decides (client 2026-12-03). A Unit without unit number carrying its own
    # SDAT account, owner and parcel; never flagged; not paired with the MA blank rows.
    assert owners(db, '07000004') == ['OWNER D'], owners(db, '07000004')
    check(db, "EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR u ON u.UPRID = x.UPRID "
          "JOIN dbo.UNIT un ON un.UPRID = u.UPRID WHERE u.AccountNumber = '07000004' AND un.UnitNumber IS NULL "
          "AND x.IdentifierType = 'PARCEL_ID' AND x.IdentifierValue = 'P-D') "
          "AND (SELECT COUNT(*) FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR u ON u.UPRID = x.UPRID "
          "WHERE u.AccountNumber = '07000004' AND x.IdentifierType = 'SOURCE_RECORD_ID') = 1",
          'No-CondoUnit Unit lost its parcel or shares its Unit with another source record.')
    # 702 TWIN CT: one blank MA row, no numbered Unit. The SDAT row of another account must not
    # take the MA row's blank Unit (the MA/SDAT blank pair is for rows of one account).
    assert roots(db, '07000012') == [], roots(db, '07000012')
    twin = sorted(sql(db, unit_under('C000903') + " WHERE a.NormalizedAddress LIKE '702 TWIN%';").splitlines())
    assert twin == ['NULL|07000012|702 TWIN CT TEST CITY 20850', 'NULL|NULL|702 TWIN CT TEST CITY 20850'], twin
    assert owners(db, '07000012') == ['OWNER L'], owners(db, '07000012')
    print('PASS: unvalidated, ambiguous, and non-candidate SDAT units keep the R10 Condo path; '
          'no CondoUnit at a C Number Building is its Unit without number, not flagged', flush=True)

    assert owners(db, '07000001') == ['OWNER A'] and owners(db, '07000002') == ['OWNER B']
    check(db, "NOT EXISTS (SELECT 1 FROM dbo.UPR r JOIN dbo.UPR_CONTACT uc ON uc.UPRID = r.UPRID "
          "JOIN dbo.CONTACT c ON c.ContactID = uc.ContactID WHERE r.AccountNumber = 'C000901' "
          "AND r.ParentUPRID IS NULL AND c.OrganizationName IS NOT NULL)", 'Complex took a Unit owner.')
    check(db, "NOT EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR r ON r.UPRID = x.UPRID "
          "WHERE r.AccountNumber = 'C000901' AND x.IdentifierValue IN ('07000001','P-A'))",
          'Complex took a Unit account or parcel.')
    check(db, "EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR u ON u.UPRID = x.UPRID "
          "WHERE u.AccountNumber = '07000001' AND x.IdentifierType = 'ACCOUNT_NUMBER' AND x.IdentifierValue = '07000001') "
          "AND EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR u ON u.UPRID = x.UPRID "
          "WHERE u.AccountNumber = '07000001' AND x.IdentifierType = 'PARCEL_ID' AND x.IdentifierValue = 'P-A') "
          "AND EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN dbo.UPR u ON u.UPRID = x.UPRID "
          "JOIN dbo.UNIT un ON un.UPRID = u.UPRID WHERE x.SourceSystem = 'KDAT' AND x.IdentifierValue = '9601' "
          "AND un.UnitNumber = '101')", 'Unit lost its SDAT account, parcel or source link.')
    check(db, "EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE cl JOIN dbo.UPR u ON u.UPRID = cl.DescendantUPRID "
          "JOIN dbo.UPR r ON r.UPRID = cl.AncestorUPRID WHERE u.AccountNumber = '07000001' "
          "AND r.AccountNumber = 'C000901' AND cl.[Level] = 2)", 'Unit closure level is not 2.')
    print('PASS: Unit keeps its SDAT account, owner and parcel; parent does not; closure level 2', flush=True)

    # MA MultiFamily rows without a unit number get a Unit with NULL UnitNumber (no N/A).
    assert sql(db, unit_under('C000902') + ' ORDER BY a.NormalizedAddress, un.UnitNumber;').splitlines() == [
        'NULL|NULL|500 SHARED WAY TEST CITY 20850',
        'NULL|NULL|502 SHARED WAY TEST CITY 20850',
        '2|07000007|502 SHARED WAY TEST CITY 20850'], sql(db, unit_under('C000902') + ';')
    assert roots(db, 'C000906') == ['Property']
    assert sql(db, unit_under('C000906') + " WHERE un.UnitNumber = 'A';") == 'A|07000010|1000 SOLO LN TEST CITY 20850'
    assert sql(db, "SELECT COUNT(*) FROM dbo.UPR b JOIN dbo.UPR r ON r.UPRID = b.ParentUPRID "
               "WHERE r.AccountNumber = 'C000905' AND b.EntityTypeID = (SELECT EntityTypeID FROM dbo.REF_ENTITYTYPE "
               "WHERE Description = 'Building');") == '3', 'ZIP conflict must not be consolidated'
    print('PASS: shared address blocks only that Building; single-address C Number Property gets its Unit', flush=True)

    assert sql(db, "SELECT COUNT(*) FROM dbo.UNIT WHERE UnitNumber = 'N/A';") == '0'
    assert sql(db, "SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('dbo.UNIT') AND name = 'BuildingID';") == '0'
    check(db, "NOT EXISTS (SELECT 1 FROM dbo.UNIT un JOIN dbo.UPR u ON u.UPRID = un.UPRID "
          "LEFT JOIN dbo.BUILDING b ON b.UPRID = u.ParentUPRID WHERE b.UPRID IS NULL)", 'Unit parent is not a Building.')
    for table, user_columns in (('UPR', ('CreationUserID',)), ('ADDRESS', ('CreationUserID',)),
                                ('COMPLEX', ('CreationUserID',)), ('PROPERTY', ('CreationUserID',)),
                                ('CONDO', ('CreationUserID',)), ('BUILDING', ('CreationUserID',)),
                                ('UNIT', ('CreationUserID',)), ('CONTACT', ('CreationUserID',)),
                                ('UPR_ADDRESS', ('CreationUserID',)), ('UPR_CONTACT', ('CreationUserID',))):
        deleted = 'DeletedInd'
        conditions = ' OR '.join([f'{c} IS NULL' for c in user_columns + ('LastUpdateUserID',)]
                                 + ['LastUpdateDate IS NULL OR LastUpdateDate <> CreationDate']
                                 + ([f'{deleted} <> 0'] if deleted else []))
        assert sql(db, f'SELECT COUNT(*) FROM dbo.{table} WHERE {conditions};') == '0', table
        assert int(sql(db, f'SELECT COUNT(*) FROM dbo.{table};')) > 0, table
    assert sql(db, "SELECT COUNT(*) FROM dbo.AuditLog WHERE UpdatedBy IS NULL OR LastUpdated IS NULL "
               "OR CreationUserID IS NULL OR LastUpdateUserID IS NULL OR DeletedInd <> 0;") == '0', 'AuditLog metadata'
    assert sql(db, "SELECT COUNT(*) FROM dbo.UPRSTATUSHISTORY WHERE UpdatedBy IS NULL;") == '0', 'history UpdatedBy'
    assert sql(db, "SELECT COUNT(*) FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.UPR_CLOSURE') "
               "AND name LIKE '%Loader%';") == '0', 'client closure indexes were not reused'
    print('PASS: record metadata filled; no N/A; Unit parent is its Building; client closure indexes reused', flush=True)

    before = sql(db, SNAPSHOT)
    last_audit = sql(db, 'SELECT MAX(AuditID) FROM dbo.AuditLog;')
    load(db)
    assert sql(db, SNAPSHOT) == before, 'unchanged rerun changed the hierarchy'
    business = sql(db, f"SELECT COUNT(*) FROM dbo.AuditLog a JOIN dbo.REF_ENTITY_IDENTIFICATION e "
                   f"ON e.EntityID = a.EntityNameID WHERE a.AuditID > {last_audit} AND e.EntityName <> 'UPR_HIER_LOAD';")
    assert business == '0', f'unchanged rerun wrote {business} business audit rows'
    print('PASS: unchanged rerun is idempotent (no business audit events)', flush=True)

    # An N/A left by an earlier loader is cleared to NULL, with metadata and audit.
    sql(db, "UPDATE un SET UnitNumber = 'N/A' FROM dbo.UNIT un JOIN dbo.UPR u ON u.UPRID = un.UPRID "
            "WHERE un.UnitNumber IS NULL AND u.ParentUPRID IN (SELECT b.UPRID FROM dbo.UPR b JOIN dbo.UPR r "
            "ON r.UPRID = b.ParentUPRID WHERE r.AccountNumber = 'C000902');")
    last_audit = sql(db, 'SELECT MAX(AuditID) FROM dbo.AuditLog;')
    load(db)
    assert sql(db, "SELECT COUNT(*) FROM dbo.UNIT WHERE UnitNumber = 'N/A';") == '0'
    assert sql(db, "SELECT COUNT(*) FROM dbo.UNIT WHERE LastUpdateDate > CreationDate;") == '2'
    assert sql(db, f"SELECT COUNT(*) FROM dbo.AuditLog a JOIN dbo.REF_ENTITY_IDENTIFICATION e ON e.EntityID = a.EntityNameID "
               f"WHERE a.AuditID > {last_audit} AND e.EntityName = 'UNIT' AND a.OperationType = 'UPDATE' "
               "AND a.NewValue LIKE '%UnitNumber = <NULL>%';") == '2'
    print('PASS: earlier N/A unit numbers are cleared to NULL with LastUpdate metadata and audit', flush=True)

    # Client read/search scripts compile and run against the November 2026 names.
    unit_101 = sql(db, "SELECT u.UPRID FROM dbo.UPR u WHERE u.AccountNumber = '07000001';")
    for script, edit in (('scripts/list_upr_hierarchy.sql', None),
                         ('scripts/demo_upr_property360.sql',
                          ("DECLARE @SearchValue NVARCHAR(300)=N'24';", f"DECLARE @SearchValue NVARCHAR(300)=N'{unit_101}';")),
                         ('scripts/search_upr_master.sql', None),
                         ('scripts/check_upr_client_schema.sql', None)):
        text = (ROOT / script).read_text().replace('UPRXDB_TEST', db)
        if edit:
            assert edit[0] in text, script
            text = text.replace(*edit)
        result = sql(db, text)
        assert 'Msg ' not in result, (script, result[-2000:])
        if script.endswith('check_upr_client_schema.sql'):
            assert 'PASS: required names visible' in result and 'CORE_MISSING' not in result, result[-2000:]
    # usp_UPR_Search is created here; executing it needs dbo.UPR_CONDO_LEGACY
    # (absent from the client layout) - a separate, pre-R12 limitation.
    print('PASS: listing, Property 360 demo and schema check run, search procedure compiles, on the new names', flush=True)

    # 2. SDAT condos loaded before their C Number arrived are not moved.
    up = new_database('CNumberLater')
    client_layout(up)
    cnumber_fixture(up)
    held = sql(up, "SELECT COUNT(*) FROM dbo.MAIncomingTableX1 WHERE Account = 'C000901';")
    sql(up, "SELECT * INTO dbo.HeldMA FROM dbo.MAIncomingTableX1 WHERE Account = 'C000901'; "
            "DELETE FROM dbo.MAIncomingTableX1 WHERE Account = 'C000901';")
    load(up)
    assert roots(up, '07000001') == ['Condo'] and roots(up, '07000004') == ['Property']
    unit_9601 = sql(up, "SELECT UPRID FROM dbo.EXTERNAL_IDENTIFIER_XREF WHERE SourceSystem = 'KDAT' "
                    "AND IdentifierType = 'SOURCE_RECORD_ID' AND IdentifierValue = '9601';")
    # The load may add MAIncomingTableX1.StreetSuffix (R15), so name the held columns.
    sql(up, "DECLARE @c NVARCHAR(MAX) = (SELECT STRING_AGG(QUOTENAME(name), ',') FROM sys.columns "
            "WHERE object_id = OBJECT_ID('dbo.HeldMA')); "
            "EXEC (N'INSERT dbo.MAIncomingTableX1 (' + @c + N') SELECT ' + @c + N' FROM dbo.HeldMA'); "
            "DROP TABLE dbo.HeldMA;")
    assert sql(up, "SELECT COUNT(*) FROM dbo.MAIncomingTableX1 WHERE Account = 'C000901';") == held
    output = load(up)
    assert '|LOADED_ELSEWHERE|' in output
    assert roots(up, '07000001') == ['Condo'] and roots(up, 'C000901') == ['Complex']
    # Flagged before the C Number arrived: stays the same flagged Property (not moved).
    assert roots(up, '07000004') == ['Property'] and sql(up, "SELECT p.CondoUnitInd FROM dbo.PROPERTY p "
        "JOIN dbo.UPR u ON u.UPRID = p.UPRID WHERE u.AccountNumber = '07000004';") == '1'
    assert sql(up, "SELECT UPRID FROM dbo.EXTERNAL_IDENTIFIER_XREF WHERE SourceSystem = 'KDAT' "
               "AND IdentifierType = 'SOURCE_RECORD_ID' AND IdentifierValue = '9601';") == unit_9601
    later = sql(up, SNAPSHOT)
    load(up)
    assert sql(up, SNAPSHOT) == later
    print('PASS: condos loaded before their C Number are reported LOADED_ELSEWHERE, not moved; rerun idempotent', flush=True)

    # 3. Differential: no C Numbers in the standard seed -> identical results.
    a, b = new_database('SeedR15'), new_database('SeedR19')
    client_layout(a)
    load(a, R15)
    client_layout(b)
    load(b)
    snap_a = '\n'.join(sorted(sql(a, SNAPSHOT).splitlines()))
    snap_b = '\n'.join(sorted(sql(b, SNAPSHOT).splitlines()))
    # The only intended difference: SDAT-only accounts without CondoUnit are flagged Properties.
    # R17: no MA record is affected - every flagged account is absent from MA.
    flagged = sql(b, "SELECT u.AccountNumber FROM dbo.PROPERTY p JOIN dbo.UPR u ON u.UPRID = p.UPRID WHERE p.CondoUnitInd = 1;").split()
    assert flagged and len(set(flagged)) == len(flagged)
    in_ma = sql(b, "SELECT COUNT(*) FROM dbo.PROPERTY p JOIN dbo.UPR u ON u.UPRID = p.UPRID WHERE p.CondoUnitInd = 1 "
                "AND EXISTS (SELECT 1 FROM dbo.MAIncomingTableX1 m WHERE dbo.fn_UPR_NormalizeSDATAccount(m.Account) = u.AccountNumber);")
    assert in_ma == '0', in_ma
    for account in flagged:
        assert roots(a, account) == ['Condo'] and roots(b, account) == ['Property'], account
        snap_a = '\n'.join(x for x in snap_a.splitlines() if f'|Condo:{account}:' not in x)
        snap_b = '\n'.join(x for x in snap_b.splitlines() if f'|Property:{account}:' not in x)
    # R19 (client 12/10): an MA Condo row without a unit number is a Property of the same account at the
    # same address. Seed record 50 of 00031023 was R15's blank Unit of that Condo; its MA account and
    # parcel links go with it (the Condo keeps Units 101 / 102 and its KDAT links). MA has no owner.
    assert roots(a, '00031023') == ['Condo'] and roots(b, '00031023') == ['Condo', 'Property'], roots(b, '00031023')
    blank = 'Unit:-:700 CONDO DR BETHESDA 20814:-|'
    gone = [x for x in snap_a.splitlines()
            if blank in x or x.startswith('XREF|Condo:00031023:700 CONDO DR BETHESDA 20814:-|ADDRESS_MASTER:')]
    added = [x for x in snap_b.splitlines() if '|Property:00031023:' in x]
    assert (len(gone), len(added)) == (10, 12), (gone, added)
    assert sum('|ADDRESS_MASTER:SOURCE_RECORD_ID|50' in x for x in gone) == sum('|ADDRESS_MASTER:SOURCE_RECORD_ID|50' in x for x in added) == 1
    snap_a = '\n'.join(x for x in snap_a.splitlines() if x not in gone)
    snap_b = '\n'.join(x for x in snap_b.splitlines() if x not in added)
    assert snap_a == snap_b, '\n'.join(
        line for line in __import__('difflib').unified_diff(snap_a.splitlines(), snap_b.splitlines(), lineterm=''))
    print(f'PASS: standard hostile seed gives identical R15/R19 results ({len(snap_b.splitlines())} snapshot rows; '
          f'{len(flagged)} SDAT-only accounts Condo -> flagged Property, none in MA; the blank MA Condo row is a Property)', flush=True)

    # 4. November 3 (R12) layout: the layout check lists the gaps and changes nothing.
    stale = new_database('R12Layout')
    client_layout(stale, earlier=True)
    rename_to_november(stale)
    cnumber_fixture(stale)
    output = sql(stale, LOADER.replace('UPRXDB_TEST', stale), error=True)
    assert 'Record layout check FAILED' in output, output[-3000:]
    for table, column in (('UPR', 'LastUpdateUserID'), ('UPR', 'CreationUserID'), ('UNIT', 'DeletedInd'),
                          ('BUILDING', 'LastUpdateDate'), ('ADDRESS', 'DeletedInd'), ('AuditLog', 'LastUpdated')):
        assert f'{table}|{column}|Column used by the loader is missing' in output, (table, column)
    assert 'Invalid column name' not in output, 'later batches were compiled into errors'
    assert sql(stale, "SELECT COUNT(*) FROM dbo.UPR; SELECT COUNT(*) FROM sys.objects WHERE name LIKE 'fn[_]UPR[_]%';"
               ).splitlines() == ['0', '0'], 'layout check let the script change the database'
    print('PASS: R12-layout database stops in the layout check with the missing names; nothing changed', flush=True)
finally:
    for database in CREATED:
        sql('master', f"ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; "
            f"DROP DATABASE [{database}];")
