# UPR Master Load Project

SQL Server integration that loads **AddressMaster** and **SDAT** into the **hierarchical UPR** model (Complex / Property / Condo / Building / Unit), with address normalization, entity tables, XREF, review queue, closure, and audit logging.

**Model:** `docs/NewUPRTABLEUSED.docx` + `docs/Response.docx` (COMPLEX).  
**Old flat model** archived under `legacy/` for reference only - do not run it.

Latest delivery: [December 10 R19](CLIENT_MAIN_LOADER_2026-12-10.md) — client answers of 12/10:
an MA Condo row without a Unit value (and an SDAT row of that account without CondoUnit) is a
Property -> Building of type CONDO, not flagged; an SDAT row without CondoUnit whose account is not
in MA takes the type of the MA record at the same street address (another account; not at a C Number
Building) and is not flagged (MA types differ there: flagged UNKNWN). Earlier loads convert in place;
an account with numbered Units and blank rows under one Condo goes to review.
Send `UPR_Main_Loader_2026-12-10_R19.zip`.
Withdrawn: [December 11 R20](CLIENT_MAIN_LOADER_2026-12-11.md) (one record per account, MA Condo and
NULL-LUCategory changes) - withdrawn on 12/14 at the client's request ("Process should remain as
previous rules ... We have resolved all issues with MA"). Do not send `UPR_Main_Loader_2026-12-11_R20.zip`;
the working tree is back to R19 (commit 0e39b94), byte-identical to the R19 ZIP.
Superseded: [December 9 R18](CLIENT_MAIN_LOADER_2026-12-09.md) — client layout 12/9:
`PROPERTY.CondoUnitNullFlag` renamed `CondoUnitInd` (R16/R17 databases: `sp_rename`, values kept);
report renamed `scripts/report_condo_unit_ind.sql`.
Superseded: [December 3 R17](CLIENT_MAIN_LOADER_2026-12-03.md) — the CondoUnit rule applies to
SDAT records only: an SDAT row without CondoUnit whose account is not in MA, and not at a C Number
Building address, is a Property with `PROPERTY.CondoUnitInd = 1`; at a C Number Building it is
a Unit without unit number; MA records load as in R15 (R16's MA changes withdrawn); an R16-loaded
database converts in place.
Superseded: [December 1 R16](CLIENT_MAIN_LOADER_2026-12-01.md) — flag, statistics
(`scripts/report_condo_unit_ind.sql`), R15 corrections; its rerun table and update-script
decisions (section 6) still apply.
Superseded: [November 19 R15](CLIENT_MAIN_LOADER_2026-11-19.md) — record layout of
11/17/2026 and valid SDAT/MA records no longer sent to Review (`SDAT_MA_MATCH` tiers, MA
StreetSuffix, source text 'NULL').
Previous: [November 11 R14](CLIENT_MAIN_LOADER_2026-11-11.md) — listing speed, search by address
(`scripts/search_upr_by_address.sql`).
R13 [data structure changes and index review](CLIENT_MAIN_LOADER_2026-11-06.md) still applies;
the client layout is `ddl/03_new_upr_schema.sql`.

Earlier rules still in force: [R11 C Number Complex / Building / Unit](CLIENT_MAIN_LOADER_2026-11-02.md),
[R12 layout check](CLIENT_MAIN_LOADER_2026-11-03.md). The tests read delivered R15 and R16 from
git (commits ead1c6c, 850c41f) as baselines; release ZIPs are not kept. Audit images and the
layout-check lists are regenerated from the DDL with `tools/regen_audit_images.py` and
`tools/regen_layout_preflight.py`. Earlier guides: git history and `SESSION_HANDOVER.md`.

## Requirements

- SQL Server 2016 SP1 or later; database compatibility level 130+ for STRING_SPLIT in verification
- Target test DB (edit `USE` in scripts): e.g. `UPRXDB_TEST`

## Project Structure

```
SQL/
├── DELIVERY.md                    # Delivery package overview
├── CLIENT_MAIN_LOADER_2026-12-10.md # Current client run guide (R19, client answers 12/10)
├── CLIENT_MAIN_LOADER_2026-12-09.md # R18 column rename CondoUnitNullFlag -> CondoUnitInd
├── CLIENT_MAIN_LOADER_2026-12-03.md # R17 (superseded by R19 for MA Condo rows without a unit number)
├── CLIENT_MAIN_LOADER_2026-12-01.md # R16 (superseded; section 6 update-script decisions still open)
├── CLIENT_MAIN_LOADER_2026-11-19.md # R15 (superseded, corrected)
├── CLIENT_MAIN_LOADER_2026-11-11.md # R14 listing speed + search by address
├── CLIENT_MAIN_LOADER_2026-11-06.md # R13 data structure changes + index review
├── ddl/
│   └── 03_new_upr_schema.sql      # Hierarchical schema (run first)
├── scripts/
│   ├── check_upr_client_schema.sql # Read-only schema/audit-writer diagnostic
│   ├── check_upr_audit_result.sql # Read-only reconciliation by RunID
│   ├── install_upr_audit.sql      # Historical trigger installer; not for R8
│   ├── list_upr_audit.sql         # Historical extension-based audit report
│   ├── diagnose_upr_accounts.sql  # Read-only client account diagnostics
│   ├── load_upr_master.sql        # Hierarchical load (main deliverable)
│   ├── search_upr_master.sql      # dbo.usp_UPR_Search
│   └── run_all.sh                 # Full pipeline in one command
├── test/
│   ├── run_test_and_results.sql   # Validation report (works with real data)
│   ├── local_it_setup.sql         # Incoming tables + hostile sample data
│   ├── local_it_verify.sql        # 43 hierarchy / client-rule assertions
│   ├── run_local_it.sh            # End-to-end run on a throwaway SQL Server
│   ├── static_check_hier.py       # Hierarchical rule checks
│   └── schema_contract_check.py   # Every INSERT/MERGE vs the DDL contract
├── legacy/                        # Archived flat-model scripts (do not run)
└── docs/                          # Client specs (NewUPRTABLEUSED, Response, Program Spec)
```

For an existing client database, follow the [R13 run steps](CLIENT_MAIN_LOADER_2026-11-06.md).
Do not recreate the schema or install the historical audit extensions for this update.
The client's source-only requirements supersede older generated-name conventions.

## Run Steps

Everything at once (default loads an existing schema; `--sample-data` explicitly
recreates a disposable schema and seeds test data):

```bash
chmod +x scripts/run_all.sh
./scripts/run_all.sh localhost sa 'YourPassword'
```

Or step by step:

### 1. Create a disposable test schema only (drops + recreates UPR tables)

Skip this step for an existing client database.

```bash
sqlcmd -S localhost -E -i ddl/03_new_upr_schema.sql
```

### 2. Load incoming data

Real data: load into `dbo.MAIncomingTableX1` / `dbo.SDATIncomingTableX1` with
your own process. Sample data instead:

```bash
sqlcmd -S localhost -E -i test/local_it_setup.sql
```

### 3. Check the schema and run the UPR load

```bash
sqlcmd -S localhost -E -b -i scripts/check_upr_client_schema.sql
sqlcmd -S localhost -E -b -i scripts/load_upr_master.sql
```

After success, paste the printed RunID into `scripts/check_upr_audit_result.sql`
and run it in the same database. Audit writes are part of the main load.

### 4. View the validation report

```bash
sqlcmd -S localhost -E -i test/run_test_and_results.sql
```

### 5. Search UPR

Create the search procedure once (edit `USE` database name first):

```bash
sqlcmd -S localhost -E -i scripts/search_upr_master.sql
```

Then search with any criteria (NULL / omitted = ignore):

```sql
EXEC dbo.usp_UPR_Search @AccountNumber = N'00272531';
EXEC dbo.usp_UPR_Search @EntityType = N'Complex', @StreetName = N'OAK RIDGE';
EXEC dbo.usp_UPR_Search @ReasonForNoMatch = N'INSUFFICIENT_DATA', @IncludeReviewQOnly = 1;
```

The load is re-runnable: unchanged incoming data adds no business rows; a batch
audit summary is still recorded. Wiping the hierarchical tables first is only needed for a clean rebuild.

## Pre-delivery Verification

Static checks (no database needed):

```bash
python3 test/static_check_hier.py       # client rules + known regressions
python3 test/schema_contract_check.py   # every INSERT/MERGE against the DDL
```

Full end-to-end run against a throwaway SQL Server container:

```bash
docker run -d --name uprtest -e ACCEPT_EULA=Y -e 'MSSQL_SA_PASSWORD=<pw>' \
  -e MSSQL_PID=Developer -p 14333:1433 mcr.microsoft.com/mssql/server:2022-latest
test/run_local_it.sh
```

`run_local_it.sh` prepares hostile source data, loads twice, and checks hierarchy,
idempotency and search. Its native client-schema fixture checks row auditing,
readable values, preserved historical audit data, dictionary variants, closure
repair, trigger conflicts and audit-failure rollback. Set `UPR_STRESS_ROWS=200000`
to add the optional large-source fixture. These SQL Server checks have not run in
the current environment. Older trigger/context-specific tests remain historical
and are not evidence for R8.

## Source Specifications

The hierarchical model is built from the client documents in `docs/`:

- [docs/NewUPRTABLEUSED.docx](docs/NewUPRTABLEUSED.docx) - table definitions (source of truth)
- [docs/Response.docx](docs/Response.docx) - answers on COMPLEX, Condo hierarchy, AccountNumber
- [docs/Program SPEC_UPR_REC_LAYOUT_8_31_2026.docx](docs/Program%20SPEC_UPR_REC_LAYOUT_8_31_2026.docx)
- [docs/ProgramSpec_Script_8_19_2026.docx](docs/ProgramSpec_Script_8_19_2026.docx)

Each load step is commented in `scripts/load_upr_master.sql` (Steps 0-14).

## Assumptions

| Topic | Assumption |
|-------|------------|
| Incoming tables | `dbo.MAIncomingTableX1` (MasterAddress) and `dbo.SDATIncomingTableX1` (SDAT) |
| Join key | `MAIncomingTableX1.Account` = normalized `SDATIncomingTableX1.AccountNumber` (numeric accounts zero-padded to 8) |
| AccountNumber | **Required on every incoming record** - no account means reject to `UPRMATCHREVIEW_Q` (`INSUFFICIENT_DATA`), never in UPR. Column stays nullable and **not unique** on UPR itself (client Response.docx) |
| Parcel number | Optional for both MA and SDAT. Missing, blank and recognized placeholder parcels stay NULL; they do not cause Review_Q before or after loading. Other rejection reasons still apply. Existing historical review entries are retained |
| Complex rule | MA MultiFamily/Apartments + Account# + 2+ distinct MA street addresses -> COMPLEX. All valid rows on that account share its MA-derived type and Complex group, including mixed MA types and SDAT rows |
| Shared MA/SDAT accounts | Classify MA first. Shared SDAT rows inherit a unique matching MA group; unmatched/ambiguous rows go to Review_Q. SDAT-only accounts retain their Condo path. No blanket deletion of SDAT source data |
| Existing Condo correction | A single source-linked Condo with no archived manually maintained name can be reclassified to Complex with UPR/Building/Unit IDs preserved. Competing or incompatible existing roots are queued for review without adding another hierarchy |
| Condo rule | Condo root -> Building -> Unit. Unit ParentUPRID matches the UPR of UNIT.BuildingID; existing valid direct Condo-to-Unit links are repaired in R9 |
| Unit numbers | One unambiguous blank MA/SDAT pair at the same account/address shares one Unit (MA wins); both source links remain. Otherwise, real incoming `CondoUnit` / MA `Unit` value when given. Every MULTI/APT/CONDO record still gets a Unit row even when blank: a Condo/SDAT record keeps `NULL` (the source column exists, just empty); an MA record with no unit-number field gets literal `N/A`. Never an invented `MA-<id>`/`SD-<id>` label - any leftover legacy one is repaired to the same convention |
| Record type | Blank `LUCategory` -> `UNKNWN` property type; never invented as SF |
| Building names | NULL when the incoming tables supply no building name |
| Complex name | NULL when the incoming tables supply no complex name |
| Owner data | Incoming owner or NULL; account numbers are not substituted for names. Required Contact links share the source contact across each tree |
| Addresses | Source street number/name create Building + Address regardless of record type; blank street type/city/ZIP do not block. Missing State/ZIP stay NULL. Direct Address links are added to parents and Units |
| Closure Level | Distance between the ancestor and descendant: self 0, direct parent 1, grandparent 2. Existing Level type/nullability and indexes are retained; incorrect pair distances are repaired |
| Idempotency | Safe to re-run - existing UPR/XREF/contact rows are reused, not duplicated |
| Audit | Main-loader OUTPUT captures changes to 19 tables and writes native AuditLog rows with validated dictionary IDs, native record keys and readable before/after values. Existing history is preserved; no support tables or trigger installer are required. Scope is this loader, not future API/manual writes |

## Address Normalization

Per client spec example:

- Uppercase and trim all components
- Standardize street types: STREET→ST, AVENUE→AVE, ROAD→RD, LANE→LN, etc.
- `NormalizedAddress` = StreetNumber + StreetName + StreetType
- `NormalizedFullAddress` = above + City + ZIP (5-digit)

## Rollback

Business writes and their row audit events run inside a **single transaction**
and roll back on error. Retain Messages for failures; there is no separate run-history table.
Schema-ensure changes can persist for the next retry. Run the loader outside an
existing transaction.

For a clean rebuild of the hierarchical tables, simply re-run
`ddl/03_new_upr_schema.sql` - it drops and recreates every UPR table (the
incoming tables `MAIncomingTableX1` / `SDATIncomingTableX1` are untouched).

To reset data only, in dependency order:

```sql
USE UPRXDB_TEST;
DELETE FROM dbo.UPRMATCHREVIEW_Q;
DELETE FROM dbo.UPRSTATUSHISTORY;
DELETE FROM dbo.UPR_CLOSURE;
DELETE FROM dbo.EXTERNAL_IDENTIFIER_XREF;
DELETE FROM dbo.UPR_CONTACT;
DELETE FROM dbo.CONTACT;
DELETE FROM dbo.UPR_ADDRESS;
DELETE FROM dbo.ADDRESS;
DELETE FROM dbo.UNIT;
DELETE FROM dbo.BUILDING;
DELETE FROM dbo.CONDO;
DELETE FROM dbo.PROPERTY;
DELETE FROM dbo.COMPLEX;
DELETE FROM dbo.ADU;
DELETE FROM dbo.UPR;
-- Historical AuditLog entries are preserved.
```

Then re-run the load script.

## Test Data Scenarios

The sample data (`test/local_it_setup.sql`) deliberately covers hostile cases:

- Complex: one MULTI account with 3 distinct building addresses (some with units)
- MultiFamily with a single address (Property -> Building -> Unit)
- SDAT condos with and without `CondoUnit`; zero-padded account variants
- Warehouse / Office / Vacant / Park (building, no unit)
- Institutional/Community Facilities (long record type -> `INSTCF` short code)
- Blank record type (must become `UNKNWN`, not SF)
- One account on several non-multifamily addresses
- MA and SDAT rows for the same property (must merge, not duplicate)
- YearBuilt 0 and 9999; 300-character street name; garbage state; bad street
  numbers; missing zips; NULL and placeholder parcels

## Acceptance Criteria

- Hierarchy per NewUPRTABLEUSED + Response.docx (Complex / Property / Condo / Building / Unit)
- Idempotent execution (re-run adds no rows)
- Address normalization per client example
- Statistics printed at end of load
- INSERT/UPDATE/DELETE on the 23 UPR model/reference tables audited from installation onward; batch summaries and initial status history also retained
- Review queue for unmatched/insufficient records with mapped reasons
