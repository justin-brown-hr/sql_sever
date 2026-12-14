# December 14 — R20 withdrawn, R19 stays current

R20 (12/11, never committed) answered the client's 12/11 message with code: one record per account
(rows without a unit number on a Condo account -> Review, MA Condo account rule using SDAT CondoUnit,
SDAT-only mixed accounts -> Review) and NULL-LUCategory MA records no longer typing SDAT rows. Client
12/14: "You seems to be mixing things up here. Process should remain as previous rules. Our concern
should be SDAT CondoUnit with value or no value. We have resolved all issues with MA ... This will
require me to do a lot of retesting again." R20 withdrawn: loader, report, tests and docs restored to
HEAD (0e39b94 = R19; delivered files verified byte-identical to UPR_Main_Loader_2026-12-10_R19.zip).
Kept: CLIENT_MAIN_LOADER_2026-12-11.md with a WITHDRAWN banner (the client saw it) and the R20 ZIP in the
folder (user may delete it). Lesson: the 12/11 message asked for a check ("only flag CondoUnit = Null",
already true in R19) and a question (NULL LUCategory); answer such messages in text unless the client
asks for a change explicitly, and never touch MA rules without an explicit request.
R19 behavior the client was told about (12/14 reply): MA record with NULL LUCategory = Property type
UNKNWN unless its account is a Complex or it shares a full address with a typed MA record of its
account; never Condo, never flagged. Known R19 edge, left as is unless the client asks: an SDAT row
(account not in MA, no CondoUnit) whose street address has only MA records without LUCategory takes
type UNKNWN and is NOT flagged (MA_ADDRESS_TYPE counts NULL as 'UNKNWN'); R20 had flagged it.

# Current — December 10 R19 client answers of 12/10

R18 (12-09, column rename) was delivered but NOT committed when R19 was built (working tree held R18 +
`git mv` of the report). Client answers (12/10) to the R17 guide section 5 questions:
(1) different-account non-C-Number MA record at the SDAT address: "For MA follow the LUCategory only and
determine entity. Unless there is CNUMBER" = option (b); (2) MA Condo rows with blank Unit: "It should
be treated as property"; (3) UNKNWN for flagged: yes; (4) "All SDAT with CondoUnit value go as Condo
else property". No answer on the update-script decisions (R16 guide s.6) or the 11/17 sample query.
Loader:
- CONDO_WITHOUT_UNIT block (after CNUMBER_BUILDINGS_END): PathType CONDO rows with no CondoUnit and no
  Unit -> PathType PROPERTY, #Stage.CondoWithoutUnit = 1, PropertyType ISNULL(.., CONDO), GroupKey
  PROPERTY|account|address (MA/SDAT blank pair shares it). NeedsUnit 0 for them.
- MA_ADDRESS_TYPE block: SDAT row, HasMAAccount 0, not IsAddressMatchedUnit, PROPERTY, CondoUnit NULL,
  and NOT in #CNumberSdatMatch (any outcome - LOADED_ELSEWHERE etc. stay flagged as in R17), MA rows at
  the same NormalizedStreetAddress (+ZIP5 if both) -> one distinct type: take it, SdatMatchMethod
  MA_ADDRESS_TYPE, not flagged; >1 types: MA_ADDRESS_TYPE_CONFLICT, flagged UNKNWN.
- #ParentGroup.CondoWithoutUnit / TypeFromMAAddress; #Reclassify TO_PROPERTY also for those; flag-sync
  also sets PropertyTypeID from MA when the current type is UNKNWN; #OverlapPairs excludes
  IsAddressMatchedUnit; type-change review rows now carry ADDRESS_MASTER/MA_Account for MA groups.
- Metrics 41-62 (new 46, 48, 49, 50; renamed 53-55; 61/62 now "expected 0"); Condo grid MA label
  "MA Condo with a blank Unit (earlier load; see review)"; report section 5 likewise.
Upgrade (R15-R18 DB): all-blank Condos convert in place; an account with numbered Units + blank rows
under one Condo is UNSAFE (needs a 2nd root) -> review, unchanged (test fixture: 00031023, 08000007,
08100005; +08000004 after R15). Guide recommends a fresh load for those.
Tests: check_condo_unit_null 10 (new fixture rows 800051-800056 / 8051-8055, R15/R16/R17 upgrade
sections rewritten), check_cnumber_buildings differential accepts exactly the 00031023 record-50 change
(blank Unit -> Property; MA account/parcel links move with it; no owner since MA has none).
Scale (100k MA / 110k SDAT, one run each, 12/10): R19 fresh 1,734 s (R17 same session 1,660 s), rerun
303 s / 0 writes, report 4 s. The generator's 2,000 SDAT-only rows (2%) sit at MA SF addresses of other
accounts -> MA_ADDRESS_TYPE (type SF, not flagged); flagged 2,006 -> 6 (seed). 1 MA blank condo row ->
Property. R17-loaded copy + rename + R19: 380 s, 2,000 flag/type updates, 1 Condo to review (mixed);
second run 332 s, 0 writes.

# December 9 R18 PROPERTY.CondoUnitNullFlag renamed CondoUnitInd

R17 (12-03) was delivered and committed (cb089e5 = UPR_Main_Loader_2026-12-03_R17.zip). Client 12/9:
"Change CondoUnitNullFlag to CondoUnitInd" (PROPERTY DDL otherwise identical, BIT NULL). R18 renames
the column everywhere (DDL, checker CORE via sync_schema_check_core, loader incl. #ParentGroup column,
preflight + audit images regenerated, report). Same values/meaning (1 = SDAT row w/o CondoUnit, no
similar MA record). Report file renamed scripts/report_condo_unit_ind.sql (git mv); its column check
is now its own batch (RAISERROR + SET NOEXEC ON) - before, a missing column failed the batch at
compile time and the THROW hint never showed. Layout check adds a row naming
`EXEC sp_rename N'dbo.PROPERTY.CondoUnitNullFlag', N'CondoUnitInd', N'COLUMN';` when only the old
column exists. Tests: R16/R17 baselines run on a layout renamed back to CondoUnitNullFlag
(check_condo_unit_null.build_old_name); new check: R17-loaded DB + rename + R18 writes nothing, values
kept. Scale not rerun (names only). No rule changes; R17 open questions unanswered.

# December 3 R17 CondoUnit rule for SDAT records only (+ C Number address)

R17 was not sent on 12/2; it is re-dated 2026-12-03 (ZIP UPR_Main_Loader_2026-12-03_R17.zip, guide
CLIENT_MAIN_LOADER_2026-12-03.md; the 12-02 ZIP/guide were removed). Client (12/3): "if the SDAT record
has similar MA record, script should check if the MA record has a CNUMBER or LUCategory record type,
which overrides how it's processed." Read as: same account (already MA decides) or validated C Number
Building street address. Change: #CNumberSdatMatch no longer has outcome NO_CONDO_UNIT, so an SDAT row
without CondoUnit (account not in MA) at a validated C Number Building is IsAddressMatchedUnit = 1, a
Unit with UnitNumber NULL and its own account/owner/parcel; CONDO_UNIT_NULL block moved after
CNUMBER_BUILDINGS_END with IsAddressMatchedUnit = 0; such a row never takes the MA/SDAT blank pair slot
(BlankSDAT and pair key exclude IsAddressMatchedUnit), and the Step 8 #OverlapPairs repair excludes
it too (without that, every rerun sent 07000012 to review as an unsafe blank-unit overlap; the repair
could also have merged the two Units). New metric 45 (metrics now 41-58). Already
loaded flagged Property at that address = LOADED_ELSEWHERE, not moved (R11 rule). Open: SDAT row at an
address of a different, non-C-Number MA account: join it (a), take its LUCategory and clear the flag
(b), or leave as is (today). Fixture: 07000004 (now a Unit), 07000012 at 702 TWIN CT (pair guard).
Scale numbers below are from the 12-02 build; scale data has no C Number groups.

## December 2 work (R17 core)

Client (12/2): "CondoUnitFlag only affect condo records coming from SDAT only. NOT MA records which
has LUCategory record types ... does not affect an MA records grouped by CNUMBER". R17 withdraws R16's
MA changes: (1) the UPDATE that made an MA Condo account without any unit number a PROPERTY is gone;
(2) NeedsUnit is back to R15 (PathType CONDO always gets a Unit, UnitNumber NULL when blank).
CONDO_UNIT_NULL: flag only when HasMAAccount = 0. Upgrade of an R16 database: #Reclassify TO_CONDO also
takes a Property whose PropertyTypeCode = 'CONDO' (only R16 made those); the XREF move after Step 11
now moves any source link sitting on a Condo root to its Unit (Unit -> Building -> root; only R16
linked records to a Condo root). Condo check split: SDAT-only Condos (expected 0) vs MA Condos
(information, #CondoCheck.FromMA = an ADDRESS_MASTER XREF below the root); report section 5 likewise.
Metrics renumbered 52-57. Baselines: R10/R15 ZIPs were removed from the folder; tests read R15/R16
via `git show ead1c6c|850c41f:scripts/load_upr_master.sql` (check_cnumber_buildings.git_loader).
Tests: check_condo_unit_null.py 9 (adds MA-equals-R15 and R16-upgrade), check_cnumber_buildings 12
(differential now R15 vs R17: only SDAT-only flagged accounts differ), review samples 4, listing 5,
closure indexes 9. Scale (100k MA / 110k SDAT, one run each): fresh 1,532 s (R16 same session 1,428 s,
R16 on 12/1 1,540 s), rerun 273 s with 0 writes, report 3 s; R16-loaded copy + R17 272 s (1 UPR row
added = the blank MA Unit R16 dropped; 0 converted, the scale data has no unit-less MA Condo), second
run 0 writes. 2,006 flagged, 10,002 Condos. Open with client: R16 guide section 6 decisions; UNKNWN type;
mixed SDAT account; SDAT-only no-CondoUnit row at a C Number address (answered 12/3: Unit); MA Condo
rows with blank Unit (information only today).

---

# December 1 R16 CondoUnitNullFlag + R15 corrections (superseded by R17 for MA records)

Client: SDAT condo records with CondoUnit NULL -> PROPERTY with new PROPERTY.CondoUnitNullFlag=1;
every Condo must have unit numbers; statistics; and an update script (requirements still being
completed by the client). R16: #Stage.CondoUnitNull (SDAT-only account, or MA Condo account without
any unit number), PathType PROPERTY, type UNKNWN, no Unit; others flag 0 (pre-column rows stay NULL).
No blank Condo Units. CONDO_UNIT_RECLASSIFY converts Condo<->flagged Property in place when safe
(blank Units merged into root via #BlankUnit/#OverlapRepair), else review. Flag sync UPDATE.
LOADED_AS_OTHER_TYPE guard: PROPERTY groups whose records are all linked under another root type go to
review (R14 and earlier added one duplicate Property root per run). Summary metrics 41-55, grids,
scripts/report_condo_unit_null_flag.sql. @SdatOnlyWithoutCondoUnit removed.
R15 was WRONG in: StreetSuffix on MultiFamily/Apartment/Condo rows (C Number matching, one-address MF ->
Complex) and tier-3 ties to Review; both fixed. The R15 guide/report also presented made-up MA fixture
addresses as findings about the client's samples; corrected, real cause still unknown (query in R16 guide).
Rerun behaviour matrix (insert-only: owner/parcel/year/type/unit/account changes not applied, removed
records untouched) is section 6 of the R16 guide, with the decisions needed for an update script.
Rerun at scale did not finish before R16 (SEARCH-002 guard, overlap review insert; both rewritten).
Tests: check_condo_unit_null.py 7 (new), check_review_samples.py 4, check_cnumber_buildings.py 12,
listing 5, closure indexes 9. Test SQL Server must be bound to 127.0.0.1 (was exposed).

---

# Current — November 19 R15 layout 11/17/2026 + valid records in Review

Client (temp/): UPR_Layout_11_17_2026.txt (now ddl/03; DeletedInd everywhere again, REF_CONTACTTYPE
still DeleteInd; metadata on REF_*, UPR, UPR_ADDRESS, UPR_CONTACT, CONTACT, ADU, AuditLog; AuditLog and
UPRSTATUSHISTORY ChangedBy/ChangeDate -> UpdatedBy/LastUpdated; IX_AuditLog_UPRID and
IX_UPRSTATUSHISTORY_UPRID added). As sent its REF_ENTITYTYPE/CONTACTTYPE/ROLETYPE/ADDRESSROLE seed
INSERTs fail (Msg 515, NOT NULL CreationUserID); project copy fixes only those INSERTs.
Valid_Records_in_Review.docx: SDAT samples (CondoUnit NULL) rejected. Real cause (reproduced with R14,
test/client_review_samples.sql): SDAT account exists in MA but no MA row of the account has the same
street -> NO_ADDRESS_MATCH. R15 SDAT_MA_MATCH tiers: 3 STREET_SPELLING (fn_UPR_LooseStreetKey: base
number + name w/o spaces/punct/direction), 4 ACCOUNT_ONLY (account has one MA group), else OWN_PROPERTY;
tiers 3-4 consolidate to the MA address (SourceFullAddress kept). Only multi-group ties -> review.
Also: source text 'NULL' = no value (fn_UPR_SourceText via derived source tables), MA StreetSuffix part
of street number (822-H; loader adds the column if absent), @SdatOnlyWithoutCondoUnit switch (default
CONDO, client to confirm), review detail + match-method grids. Tools: tools/sync_schema_check_core.py
(checker CORE from DDL) then regen_layout_preflight.py and regen_audit_images.py.
Tests: check_review_samples.py (new, 5 PASS), check_cnumber_buildings.py 12 PASS (R10 identical on seed).
Test env: scratchpad was wiped; mssql/server:2022-latest (16.0.4325) aborts under udocker -> use
2022-CU27-ubuntu-22.04.

---

# Current — November 11 R14 DeleteInd, listing speed, search by address

Client (temp/): ran R13 OK after renaming DeletedInd->DeleteInd in their layout and their R13
copy (report UPRLoadvR13_Report_11_09_2026.docx: 847,675 UPRs, 1158 s). Said listing and their
own UPR_BYAddress_Listing_GB.txt give no output/errors "because of index change and BuildingID".
Findings: (1) their by-address script errors nowhere; it matches NormalizedAddress (full line incl.
city+zip) against the street only, and its CONCAT leaves double spaces for NULL parts -> empty.
Fixed copy: scripts/search_upr_by_address.sql (prefix match via IX_ADDRESS_NormalizedAddress, parts
fallback, Unit's Building via ParentUPRID). (2) list_upr_hierarchy.sql: 11/6 layout dropped
IX_UPRSTATUSHISTORY_ParcelLookup (no UPRID index left) -> per-Condo history scan; owner apply also
not seekable. Now #ReportCondoParcel one pass (CONDO_PARCEL block) + owner joined to closure
ancestors. 240k-UPR synthetic DB: R13 >15 min in Section 2, R14 227 s whole listing; small-DB
output identical to R13. (3) Loader/DDL/checker: DeletedInd->DeleteInd everywhere (dictionary map
accepts both). Banner 2026-11-11 R14. AuditLog indexes also dropped by client (advice in guide).

---

# Current — November 6 R13 client data structure changes

Client sent temp/Data Structure Changes.docx + temp/DataStructureChanges_Layout_11_6_2026.txt
(full DDL). That DDL is now ddl/03_new_upr_schema.sql (USE name, REF_ENTITY_IDENTIFICAION
drop typo and trailing spaces fixed; old DDL in commit 1e77e58). R12 preflight on it listed
36 gaps. R13: inserts fill CreationDate/CreationUserID/LastUpdateUserID/LastUpdateDate and
DeletedInd|DeleteInd (names exactly per table) from @NowUtc/@AuditUser; updates set
LastUpdate*; UPR/COMPLEX CreatedBy, UpdatedBy dropped; ChangedDate->ChangeDate (AuditLog,
UPRSTATUSHISTORY); UNIT.BuildingID removed -> Unit's Building = UPR.ParentUPRID everywhere
(unit reuse, overlap repair, address links, listing, demo, search). R9 direct Condo->Unit
repair is now detect-and-THROW (no authority to pick a Building); CondoToComplex reparent
statement removed (64 audited DML). No N/A unit numbers: NULL; earlier N/A cleared (audited).
Reverse closure index check accepts leading DescendantUPRID + AncestorUPRID anywhere/included
(client IX_UPR_CLOSURE_Descendant reused). Audit images regenerated from DDL
(tools/regen_audit_images.py); preflight lists from diagnostic CORE (tools/regen_layout_preflight.py;
CORE for audited tables = all their DDL columns).
Tests on SQL Server 2022 (udocker): check_cnumber_buildings.py 12 PASS (client DDL), closure
index setup incl. client_2026_11, listing; offline suites and ScriptDom PASS.
Not changed: check_upr_unit_hierarchy.sql and list_upr_audit.sql (still old structures);
diagnose_upr_accounts AUDIT_LOG and usp_UPR_Search UPR_CONDO_LEGACY issues remain.
Open for client: DeleteInd vs DeletedInd naming; ADU LastUpdateUserID; dictionary PK;
duplicate closure unique index; plus earlier open questions.

---

# Cleanup — November 3

User asked to remove unnecessary md/zip files. Deleted superseded ZIPs (R9, R11, Full_Records
10-13/10-14, Property360 demo 10-08; untracked, permanent) and 21 older guides/notes (tracked,
recoverable from git) plus untracked CLIENT_MAIN_LOADER_2026-10-14.md and
CLIENT_FULL_RECORDS_2026-10-14.md (permanent; summarized in the entries below). Kept: README,
DELIVERY, this file, R11/R12 guides, R12 ZIP, R10 ZIP (baseline for check_cnumber_buildings.py).
Entries below may name files that no longer exist.

---

# Current — November 3 R12 record layout metadata names

Client renamed metadata columns (no layout document supplied): UpdatedDate->UpdateDate
(UPR/BUILDING/UNIT), IsPrimary->PrimaryInd (UPR_ADDRESS), LastUpdatedUserID/
LastUpdatedDate->LastUpdateUserID/LastUpdateDate (REF tables), CreatedDate->CreationDate,
IsActive->ActiveInd; CreationUserID and DeletedInd "now used". CreatedBy/UpdatedBy were
NOT listed and are kept - unconfirmed assumption.
Whole-word renames applied in loader, listing, demo, search, diagnose, schema check,
project DDL and tests. Dictionary seed now uses @DictionaryValueMap (both naming sets +
DeletedInd/LastUpdate*). New RECORD_LAYOUT_PREFLIGHT batch (before any CREATE): missing
CORE columns + NOT NULL no-default columns not supplied on INSERT -> grid, RAISERROR,
SET NOEXEC ON; final batch SET NOEXEC OFF. Dependency test keeps its lists in sync.
Native test check_cnumber_buildings.py (10 PASS on SQL Server 2022): R11 rules on new
names, client scripts on new names, R10 on old layout -> sp_rename -> R12 (no moves/dups,
identical to R10), stale layout stops with all six names and no change.
Found, not fixed (pre-existing, outside this request): diagnose_upr_accounts.sql reads
dbo.AUDIT_LOG; usp_UPR_Search executes against dbo.UPR_CONDO_LEGACY (absent in client).
Delivery UPR_Main_Loader_2026-11-03_R12.zip (4 files, byte-identical to scripts/).

---

# Current — November 2 R11 C Number Complex / Building / Unit

Client (Nov 2): 1) units under Complex buildings missing from Unit table;
2) normalize street-number leading zeros in both incoming tables; 3) no rule yet
to identify Buildings; proposed: C Number + MultiFamily -> Complex, distinct
addresses -> Buildings (validated), SDAT address match -> condo Units.

Cause of 1: C Number = MA Account `C<digits>` (legacy loader same assumption);
SDAT condo accounts never equal it, so SDAT condos became separate Condo roots.
R11 Step 4 block CNUMBER_BUILDINGS_BEGIN/END: #CNumberBuilding (CNumber, street
address, ValidationStatus VALIDATED | ZIP_CONFLICT | SHARED_WITH_OTHER_ACCOUNT |
EXISTING_ROOT_REVIEW), #CNumberSdatMatch (KDAT, HasMAAccount=0, street + compatible
ZIP; Outcome ASSIGNED | NO_CONDO_UNIT | AMBIGUOUS_BUILDING | BUILDING_NOT_VALIDATED |
LOADED_ELSEWHERE). ASSIGNED rows join the Building group (IsAddressMatchedUnit=1,
NormalizedFullAddress = chosen MA address, original in SourceFullAddress). Validated
Complex MA City/ZIP variants consolidate to one Building. Parent excludes matched
rows' account/owner/parcel (Step 6, 11); Unit gets UPR.AccountNumber, ACCOUNT_NUMBER
and PARCEL_ID XREFs and OWNER contact (Steps 9-11, all audited; 63 -> 66 DML).
#BuildingSrc prefers rows with SourceFullAddress NULL (identical when no R11 rewrite).
Rows R10 already loaded elsewhere are NOT moved. Single-address C Number stays
Property; APT counts as MultiFamily. Review grids: @ShowCNumberReview (default 1).
Issue 2: leading zeros were already stripped; R11 also strips tab/CR/LF/NBSP.

Also fixed latent R6+ bug: static UPDATE REF_ENTITY_IDENTIFICATION.EntityID failed
compile (Msg 8102) when EntityID is IDENTITY (project DDL). Now sp_executesql.

VERIFIED ON REAL SQL SERVER 2022 CU27 (udocker container, no docker/sudo here):
new test/check_cnumber_buildings.py PASS (fixture, rerun idempotent, R10->R11
upgrade, R10/R11 identical on standard seed 501 snapshot rows); check_closure_index_
setup.py PASS (first native run of R10 index work); check_hierarchy_listing PASS;
150k synthetic rows R10 1019s vs R11 935s (udocker, relative only). ScriptDom parse,
audit coverage, static/offline checks PASS. check_ma_precedence and check_client_
schema_load are stale (old audit layout/R8 banner/batch bugs) and were not fixed.
Not run on client data. Delivery UPR_Main_Loader_2026-11-02_R11.zip (one SQL file
identical to scripts/load_upr_master.sql). Guide CLIENT_MAIN_LOADER_2026-11-02.md
with questions (C Number column?, APT?, single-address Complex?, unit zeros).

---

# Current — October 14 R10 closure index collision

Client R9/400k screenshot in UPR7XDB_TEST fails custom50007 in Step12:
IX_UPR_CLOSURE_Descendant exists incompatible. Actual definition unknown; this is
name/definition guard, not evidence of capacity failure. Main CATCH rolls back.

Changed load_upr_master.sql R10: same index compatibility predicates, reuse by
metadata; if preferred name occupied choose _Loader1/_Loader2 etc. via quoted
identifier dynamicDDL; preserve all existing definitions/constraints/Level. Moved
setup after early duplicate-pair check inside transaction before Step1 businessDML.
Both forwardunique and reverse indexes handled. Step12 distanceDML unchanged.
Token comparison to deliveredR9 proves executable code outside index setup and
release banner unchanged. Separate Condo sibling scenario remains unconfirmed.

New scripts/check_upr_closure_indexes.sql read-only metadata flags/keys/includes
and two compatibility verdicts. New native test/check_closure_index_setup.py needs
SQLServercontainer; NOT RUN. Expanded offline index tests exercise predicates and
collision naming/reuse; parser includes renderedDDL /tmp/upr-r10-index-ddl.sql.
Closure, dependency, schema, R9 unit-parent regressions PASS. No SQLServerruntime
or400kthroughput verification. Do not overstate validation or actual clientindex.

Delivery UPR_Main_Loader_2026-10-14_R10.zip twoSQLfiles: datedcomplete loader and
indexdiagnostic. Guide CLIENT_MAIN_LOADER_2026-10-14.md; instruct edit USE from
UPRXDB_TEST to intended client DB before fullrerun. No step12-only run/dropindexes.
R9ZIP retained. Prior Oct14selective listing work preserved; loader change separate.
No uploads, client messages or database commands executed externally.

---

# Current — October 14 selective listing and Condo scenario

Client confirms Oct13 listing ran successfully, requests editable entity selection
for planned 300k test on Oct15. Added @FilterEntity to scripts/list_upr_hierarchy.sql:
NULL/ALL/blank all; six singular entity names case-insensitive; clear validation on
invalid/ambiguous/missing dictionary mapping. Resolve ID once. Build root context,
then prune #ReportTree before detail lookups, optional metadata and association
queries. Summary/checks filter selected entity too. @ShowCompletenessChecks optional,
existing @ShowAllAssociations retained; both default1. Account/root cap semantics
unchanged; cap precedes entity filter (can yield no matching rows). No loader edits.

Package UPR_Full_Records_2026-10-14.zip is one dated SQL file byte-identical to source.
Guide CLIENT_FULL_RECORDS_2026-10-14.md. Oct13 ZIP retained as successful prior version.
Parser/offline actual-query tests PASS; SQLServer integration test extended but NOT
run; no 300k performance claim. Default still traverses all roots for context.

Scenario: client proposes SDAT Condo + MA Unit as siblings under Building. R9 assumes
root Condo->Building->Unit; grouping/repair/matching need review. Report can traverse
existing mixed children, but loader support NOT implemented. Asked asynchronously
for sample SDAT account, MA record ID, building ID, unit number, and same vs different
space determination. No answer yet. Source system alone cannot establish identity;
legal/physical records may need links instead of duplicate siblings/automatic merge.

---

# Current — October 13 full-record listing

Client wants the existing UPRID/account/owner/address/building/unit listing sent in
Freelancer. Updated scripts/list_upr_hierarchy.sql and packaged its identical dated
copy in UPR_Full_Records_2026-10-13.zip (one SQL file). Guide CLIENT_FULL_RECORDS_2026-10-13.md.
No upload/message sent to Freelancer; user must attach file there.

Report retains SSMS database selection, removes missing UPR_CONDO_LEGACY dependency,
late-binds optional ADU/BuildingNumber columns, carries root account/ancestor owner
with source UPRIDs, handles personal OWNER contacts separately from agent contacts,
current address fallbacks with provenance, linked Building fields on Units, all
address/contact associations in extra grids. No invented building number, no JSON,
no permanent mutations. Default includes unresolved UPRs with unknown root/level.
R9 hierarchy checks flag direct Condo units; report displays actual ParentUPRID depth.
Existing closure is used for inheritance and must be consistent with ParentUPRID.

New test/check_full_listing_offline.py tests actual SQL fragments with SQLite dialect
translation. Parser and offline tests pass; no SQL Server runtime/performance test.
Updated check_hierarchy_listing fixture for absent legacy/ADU, explicit database and
R9 unit rules. check_sept17_review invokes report with database context now that USE
is removed. Loader/search/demo unchanged. Earlier uncommitted changes preserved.
Prior R9 source binding issue is separate and unresolved pending actual source names;
scripts/check_r9_source_binding.sql remains the diagnostic. Do not claim it fixed.

---

# Current — October 8 R9 Condo unit hierarchy

Client screenshots: first Condo24/account00118285, Building147901 parent24,
Unit345168 parent24/level1; second Complex24/account02688618 with Units207074/5
under Buildings88787/8. Different records despite same UPRID24. Archived R4 and R8
BOTH have direct Condo->Unit rule; this is not demonstrated R8-only regression.
Latest client requirement Unit at root level2 supersedes old Condo-specific rule.

Main now R9: new units all parent=BuildingUPRID; duplicate repair uses Building
parents too. Existing direct Condo units repaired after Step1 ref IDs, before source
reuse, via UNIT.BuildingID. Guard exactlyoneUNIT, existsBuildingUPR/rightEntityType,
same rootCondo, leafUnit. Wrong links return diagnostic+rollback, no ID guessing.
UPRParent/UpdatedBy/UpdatedDate change only for repair; native IDs/XREFs preserved.
Audited OUTPUT copies R8 text encoding. Added repair-count statistic. NormalStep12
rebuilds true pairdistances, no closure schema/type alterations. Main63auditedwrites.

New scripts/check_upr_unit_hierarchy.sql verifies ALL units match linked Building
and root distances2, building1, self0. Root24 details show database/account/type.
New test/check_condo_unit_parent.py executes actualcandidate/querychecker inSQLite;
valid/invalid mappings/idempotency/IDs/links tested. Existing native SQLServerfixture
extended for repairaudit/reruns but NOT RUN. Existing static/schema/dependency,
closure/index, auditimage/batches, demo, runner, parserchecks PASS. AST comparison
against transformedR8 confirms unchanged existingbusinessDML except intendedrule;
newrepair separatelychecked. NoSQLServerruntime or throughputvalidation available.

Delivery UPR_Main_Loader_2026-10-08_R9.zip EXACTLY TWO files: datedcomplete main plus
unitchecker. R8ZIP archived unchanged. Guide CLIENT_MAIN_LOADER_2026-10-08.md.
Existing R8audit/schema/fullclosurecheckscripts remainapplicable; not resent.
Search/Property360demo unchanged, remainsseparatecurrentone-fileZIP. No commits.
TemporarybeforeR9baseline /tmp/upr-r8-before-r9.sql; auditexport /tmp/upr-r9-outputs.json;
renderedsql /tmp/upr-r9-sql. Do not rerun /tmp/upr_r9_edit.py one-shot edits.

---

# Current — October 8 Search Example / Property 360 demo

Read /home/user/Downloads/Search Example.docx text and all three embedded diagrams.
Client asks for demo searches by address/account/parcel/owner/unit/MPDU/loans/case/
license, explicit UPRIDs and full property context. User answered missing-source
question: use existing external identifiers and clearly mark details unavailable.

Added scripts/demo_upr_property360.sql: standalone read-only SSMS script, modes
SEARCH/360/SOURCES, no USE/installation/permanent DML/JSON. Exact core-column
metadata checks before fixed parameterized dynamic batch compiles. Duplicate
addresses remain separate by UPRID/type; current address and OWNER contact links;
physical display priority; source/type pairs required for external-category search.
MPDU/loans permit NULL value to list loaded links for confirmed pair. Missing
regulatory/program details explicitly unavailable, no guessed statuses. Whole tree
from root found by actual ParentUPRID upward traversal; selected unit remains
labeled, cycle/orphan/node/depth guards. Core properties, addresses, contacts,
external links, status history in readable numbered grids. No AuditLog reads.
Authorized staff SSMS only, not a public API or new authorization mechanism.

Client file demo_upr_property360_2026-10-08.sql in one-file ZIP
UPR_Search_Property360_Demo_2026-10-08.zip. Guide CLIENT_SEARCH_DEMO_2026-10-08.md.
R8 loader package remains current separately; no loader/search/API edits this turn.
New test/check_demo_property360.py extracts actual dynamic SQL and tests actual
search, address preparation and tree expansion in SQLite. All16tables/requiredcols
match projectDDL. Microsoft ScriptDom outer+inner batch parse pass. SQL Server
execution and performance NOT tested: no runtime/client connection available.

---

# Current — October 6 R8 native readable row auditing

Client needs written AuditLog before a 200,000-record test, UPR written counts,
and no new JSON table values. User explicitly answered: preserve historical audit
values; new entries/results readable. This supersedes old trigger-install guidance.

Main loader now captures all 62 business DML statements across 19 tables through
OUTPUT into session temp tables and writes native AuditLog events in 10,000-row
batches. Native numeric record keys and UPR associations are retained. Closure
uses DescendantUPRID as EntityRecordID with complete pair in text. Inserts have
new image, deletes old image, updates both; images cover loader-known columns.
Readable RunID prefix and batch summary; history untouched. No permanent support
tables, trigger install/disable, or closure type/nullability changes. Conflicting
audit/JSON-writing or unreadable triggers are reported before business loading.
Twenty dictionary mappings resolved/validated without renumbering existing IDs.
UPR inserted/updated/deleted, distinct written and total database counts included.
Audits and business DML share the main transaction. No auditing of future API writes.

Current package: UPR_Main_Loader_2026-10-06_R8.zip, exactly four SQL files:
schema diagnostic, dated complete loader, check_upr_audit_result.sql (paste printed
RunID), closure check. R7 archived unchanged. CRC and source equality verified.
Current guide: CLIENT_MAIN_LOADER_2026-10-06.md. Runner no longer installs legacy
audit extensions. Earlier installer/context suites retained for history only.

Validation PASS: dependencies/dictionary/audit metadata; schema contract; hierarchy
static checks; closure paths/index predicates; runner modes; shell/Python syntax;
git diff whitespace. Microsoft ScriptDom parsed 12 SQL files including rendered
dynamic payload variants, 4 literal dynamic batches, zero errors. AST validates
62 OUTPUT captures/19 tables and proves business DML unchanged from R7 after
removing audit OUTPUT. Actual text expressions tested for NULL, quotes, backslashes,
CR/LF, Unicode and long values. SQLite test wrote 200,000 synthetic audit events
exactly once in 20 batches. This is NOT a SQL Server load/performance test.

SQL Server integration/stress fixtures prepared but NOT RUN (no server/docker or
client connection). Native fixture includes history preservation, IDs, repeats,
trigger conflict, audit failure rollback, closure repair; optional
UPR_STRESS_ROWS=200000 adds 200,000 MA rows and expects 222,000 new UPRs. Client test
still required. Never claim zero runtime errors or 200k source benchmark passed.

Offline commands: python3 test/check_client_schema_dependencies.py --audit-sql-dir
/tmp/upr-r8-sql; test/tsql_parser supports --audit-coverage main DDL baseline export.
Local .NET is /tmp/upr-dotnet/dotnet. ScriptDom build requires -p:ScriptDomPath=
/tmp/upr-dml-inspect/bin/Debug/net8.0/Microsoft.SqlServer.TransactSql.ScriptDom.dll.
R7 baseline /tmp/upr-r7-before.sql; export /tmp/upr-r8-outputs.json consumed by
python3 test/check_readable_audit_offline.py. Do not rerun one-shot /tmp generation
scripts. No commits made. Previous uncommitted corrections preserved.

---

# Latest — October 6 R7 repeat review

User requested another review to prevent repeat failures. Reviewed dictionary,
audit insert, closure, reference-ID guards and transactions. Added audit metadata
preflight for omitted required no-default columns, INT IDENTITY AuditID and
non-writable target columns. Added persisted-summary verification before marking
audit insert successful/commit. No hierarchy/schema/index/trigger changes.
Current package UPR_Main_Loader_2026-10-06_R7.zip, same 3 files; R6 archived.
Guide CLIENT_MAIN_LOADER_2026-10-06.md updated in place. All local tests/parser
pass. New actual SQLServer preflight/layout and deleted-summary rollback cases
PREPARED NOT RUN; no SQLServer/database connection. Async question asks for
client REF_ENTITY_IDENTIFICATION metadata and AuditMappingCheck results, pending.

---

# Latest — October 6 R6 NULL audit EntityNameID

Client reaches Step14 and gets error515 for NULL AuditLog.EntityNameID after
closure/status steps. Found real loader defect: manual nullable EntityID omitted
by seed (old metadata predicate considered only NOT NULL), with no subsequent
NULL check. Exact client dictionary/default/trigger state still unconfirmed.
R6 supplies manual INT key regardless nullability; repairs only one existing
UPR_HIER_LOAD NULL manual key (no default/identity/computed), preserving non-NULL
IDs. Table lock/MAX+1 allocation retained. Generated/default NULL or ambiguous
name/ID stops before business loading. Mapping rechecked before summary INSERT.
CATCH now exposes ErrorProcedure/SummaryEntityID. Read-only diagnostic adds
actual mapping, duplicate-ID report and nullable-key metadata. No closure changes.

Current ZIP UPR_Main_Loader_2026-10-06_R6.zip; guide CLIENT_MAIN_LOADER_2026-10-06.md.
R5 archived unchanged. ZIP only schema diagnostic, dated R6 main, closure checker.
Local nullable-key/audit regression, schema/dependency/closure/index checks and
Microsoft ScriptDom pass. Actual SQLServer tests for nullable keys/defaults/
duplicates/key-clearing trigger are PREPARED NOT RUN; no server/docker/sqlcmd.
Do not assert all client runtime errors fixed. Ask for dictionary diagnostic
results/error procedure if failure persists, not another guessed schema change.

---

# Latest — October5 R5 indexed nullable closure Level

Client now reachesStep12; errors5074/4922 at ALTER COLUMN Level INT NOT NULL,
IX_UPR_CLOSURE_Ancestor depends on Level. Removed existing-column alteration and
new closureCHECK creation from MAIN. Existing type/nullability/indexes/constraints
preserved. Data sync stillfillsNULL/incorrect pairdistances; postcheck rejectsNULL
ornegative values. Requested pair/reverseindexes stillensured. Legacy missingLevel
ADD INT NULL remains (onlywhenabsent). Do notdropclientindex to workaround.

MainCATCH rollsbackmaintransaction; helper/missing-columnprebatchesoutside it.
Tellclient rerunwholecorrectedfile. R5 ZIP contains datedR5main andsame2checkers;
R4archived. GuideOctober5updatedinplace. All earlieraudit/dictionaryfixesretained.
Staticdependencytest now rejectsALTERCOLUMN/newclosureCHECK/DROPINDEXinmain.
NativeclientSQLintegrationnowhasnullableLevel+ancestorINCLUDE(Level), asserts
schema/indexmetadataunchanged andNULLrepaironsecondload. Legacytestexpectnullable
addedLevel andrepairsnegativevalues/preservesclientCHECK. IntegrationUNEXECUTED.
Local schema/dependency/index/closuretests andScriptDomsyntaxpassed; noDBaccess.

---

# Latest — October5 R4 dictionary seed error50004

Client execution screenshot now reaches Step0 and throws our dictionary guard:
UPR_HIER_LOAD absent + required fields without defaults. Exact missing fields
not visible; async request asks for REF_ENTITY_IDENTIFICATION physical-layout
results. R3 overly restricted known metadata fields. R4 corrects that logic.

Seed now supplies required/no-default EntityDescription,IsActive1,CreatedDate,
CreatedBy; honors existing defaults/identity. Manual required INT EntityID gets
MAX+1 under TABLOCKX,HOLDLOCK (empty/nonpositive range->1). No existing mappings
renumbered. Lock held to outer transaction end; dictionary writers may block.
Unknown required fields returned by name; unsupported manual type or exhausted
INT max stops. New behavior disclosed in guide/commentary; no new tables/DDL.

Current ZIP UPR_Main_Loader_2026-10-05_R4.zip contains schema checker, dated
load_upr_master_2026-10-05_R4.sql matchingcanonical, closure checker. R3 archived.
Guide October5 updated in place. Original NewValue fix remains. Static schema
49INSERT/5MERGE/5OUTPUT/37arity passes; actual generated dictionary INSERTs run
underSQLite, parsedScriptDom. Actual seed-block SQLServer regression cases added
(identity/defaults,no defaults,manual IDs,exhaustion,unknown fields,repeats).
SQLServer/concurrency/rollback tests STILL UNEXECUTED. Do not claim server success.

---

# Latest — October5 R3 AuditLog spelling correction

Client reports40 editor errors and supplies clear layout: NewValue singular,
VARCHAR(MAX), OldValues VARCHAR(MAX), OperationType VARCHAR20, ChangedBy VARCHAR100.
R2 NewValues assumption was wrong for this layout. Other screenshots show older
static archive/context/run-table statements, absent from R2 outer SQL. Do not
blame all40 on version; full diagnostics still not received. Async request made.

Main now metadata-selects NewValue or previous NewValues; neither/both throws.
Dynamic parameterized INSERT captures SCOPE_IDENTITY inside dynamic scope via
OUTPUT; dynamic read selects actual payload into internal temp NewValues alias.
No audit column rename/add/type change. Optional support guarded as R2, no required
installer or added tables/triggers. Physical fresh-DDL/installer older layout left
unchanged and EXCLUDED from client package. Do not install them on client's DB.

New ZIP UPR_Main_Loader_2026-10-05_R3.zip: schema checker, uniquely named
load_upr_master_2026-10-05_R3.sql (same bytes as canonical main), closure checker.
Main first-line/PRINT marker UPR MAIN LOADER2026-10-05 R3 (spaces in actual marker).
R2 archived unchanged. New guide CLIENT_MAIN_LOADER_2026-10-05.md; no message sent.

Static dependency/schema/hierarchy/index checks pass; actual dynamic audit SQL
runs offline under both spellings and payloads retained. ScriptDom passed delivery
files+7 literal batches+4 rendered SQL statements+exact client fixture. Native
SQLServer regression now builds exact client AuditLog independently of projectDDL,
checks no supporttables, preserved history/triggers/layout, both/neither rejection,
older plural compatibility. SQLServer execution STILL NOT RUN(no server access).

---

# Additional review — October 2 R2 package rechecked

User requested a deeper review to prevent another schema-error delivery.
Microsoft .NET8 SDK installed under /tmp/upr-dotnet and pinned ScriptDom
161.9142.1 downloaded to /tmp/upr-scriptdom.nupkg. Approved network downloads;
no DB installed/accessed. Reusable syntax validator in test/tsql_parser/, build
outputs ignored. Microsoft parser passed 22 current SQL files and12 literal
dynamic batches (eight in loader). This is parsing, NOT SQL Server execution or
schema binding. Native/enhanced SQL Server integration still pending.

Read-only schema diagnostic expanded to170 columns/26 tables (core+optional),
all actual layouts/constraints/triggers. Dependency regression checks every core
table and INSERT/MERGE target column is covered. INSERT checker fixed to include
optional-INTO syntax:51 INSERTs,5 MERGEs,5 OUTPUTs,37 SELECT arities pass.
No new loader change in this review. R2 ZIP rebuilt with stronger diagnostic;
three files only and byte-verified. Guide/client message updated in place.
New native-layout integration test also checks missing-source-column diagnostic
and now substitutes all fixture DB references, avoiding a fixed-name extra DB.
Offline closure/index/hierarchy/runner checks and syntax tests passed again.

---

# Latest continuation — native client schema correction, October 2 R2

Client screenshots show 46 editor diagnostics, with missing UPR_CONDO_LEGACY,
AUDIT_LOG_CONTEXT, UPR_LOAD_RUN and AUDIT_LOG view. Full diagnostics/execution
Messages were requested but not received. Do not claim all 46 were reproduced.

Main loader now supports the existing nine-column AuditLog/dictionary without
these extensions. Guards/dynamic SQL handle optional archive/context/run history;
no AUDIT_LOG view use. Preserves existing triggers/history; incomplete installed
project audit triggers fail clearly. Native batch JSON goes into NewValues,
UPR_HIER_LOAD dictionary entry reused/seeded with generated ID only, RecordID0
means batch. No added permanent audit tables or AuditLog columns. No native
run-scoped row totals are fabricated. Live CondoName/Parcel protects conversion
when archive absent. Closure distances/index behavior remains as below.

Current delivery: UPR_Main_Loader_2026-10-02_R2.zip, exactly schema diagnostic,
main loader and closure verifier. Previous October2 ZIP archived unchanged.
Existing October2 guide/client message rewritten for R2. No client message sent.

Dependency/Condo-protection, schema, hierarchy, runner, syntax, diff and offline
closure/index checks passed (229 nodes/6068 paths). New native-layout SQL Server
integration test prepared and appended to run_local_it.sh, NOT executed: no
SQL Server/docker/sqlcmd runtime. No client DB accessed. Actual schema/results
still required to confirm all client diagnostics. Pending async request asks for
Errors/Messages and AuditLog/dictionary/CONDO definitions; do not block packaging.

---

# Previous continuation — main loader and index delivery, October 2, 2026

Cleanup requested by user: removed 16 obsolete draft snapshots, four superseded
closure client messages, one obsolete test guide and two obsolete closure ZIPs
(23 files). Archived the earlier full-release ZIP in archive/deliveries/ without
changing its contents. Current root ZIP is UPR_Main_Loader_2026-10-02.zip only.
Preserved all working scripts/tests, client source documents and technical notes.
Historical notes below record past decisions; use the October 2 guide/message.

Client fixed API yesterday and now explicitly requests the main script with
permanent closure distance generation, pair uniqueness and reverse indexing.
Main load already used self 0/edge+1; it now rejects pre-existing duplicate pairs
before business loading and ensures indexes in Step 12 after legacy Level upgrade.
Reuses an equivalent PK/unique (AncestorUPRID,DescendantUPRID); creates missing
UX_UPR_CLOSURE_AncestorDescendant INCLUDE(Level). Reuses reverse leading keys
(DescendantUPRID,AncestorUPRID); creates missing IX_UPR_CLOSURE_Descendant INCLUDE(Level).
Incompatible reserved index names stop; no silent drop/dedup. Table/column names
unchanged. Uses transactional differences, not TRUNCATE/reinsert. No API edits.

Delivery: UPR_Main_Loader_2026-10-02.zip, exactly load_upr_master.sql and updated
check_upr_closure_distance.sql (also verifies index definitions). Send this for
the main-script test, not the old repair ZIP. No manual Step 12 edits needed.
See CLIENT_MAIN_LOADER_2026-10-02.md and unsent CLIENT_MESSAGE_2026-10-02.txt.

Static/schema/runner/syntax and offline hierarchy/index-predicate tests passed.
SQL Server integration remains unexecuted (no runtime). Integration tests cover
PK reuse, missing index creation, repeat loads, duplicate prevention/fail-fast.
No client database deployment. The earlier full release is archived; obsolete
standalone closure-test ZIPs were removed during cleanup.

---

# Previous continuation — confirmed closure data correction, October 1, 2026

Reviewed subsequent client's Bigger Picture message against current source and
verified the two-file ZIP still matches. No further SQL change needed for its
distance rule. Guide/client message now clarify: retain Level column for API
compatibility; upward/downward generation are equivalent; full tree from unit
still needs root resolution plus root-subtree retrieval in the endpoint. Existing
Property360 is selected-node scope, not a full-root tree. Do not claim closure
repair alone completes that separate behavior or proves every API mapping correct.

Client explicitly says raw closure 2/2/2 is wrong; expects 24→207075=2,
88788→207075=1,207075→207075=0. This authorizes correcting stored Level semantics
while retaining table layout. Earlier API-only speculation and display-only fix
were incomplete. Source loader now uses self 0 and edge +1. Repair updates only
Level after validating all pairs against ParentUPRID, inside a transaction; no
schema/parent/identifier changes. Independent read-only verifier walks upward.

Local report/search root-depth consumers were adapted and tests updated. The
October 1 ZIP contained repair/check SQL with separate manual loader instructions.
It was superseded by the complete main-loader delivery. See the historical
CLIENT_CLOSURE_DISTANCE_FIX_2026-10-01.md notes. Its unsent reply and obsolete ZIP
were removed during cleanup.

Static/schema/runner checks and SQLite relational checks passed (229 nodes, 6068
paths). No SQL Server runtime or API source; integration tests remain pending.
No deployed changes or actual client results. Obsolete draft proposals were later
removed during cleanup. No new API endpoints or address-search
features were imported from those drafts.

---

# Historical continuation — research review, September 30, 2026

Reviewed Research_What I would change in the UPR specification.docx. Absolute
Level versus relative HierarchyDistance is coherent. Proposed closure Depth has
different semantics from current descendant-root-depth Level. Do not treat the
document as authorization to change that contract. Screenshot /api/upr/24/ancestors
returns descendants, suggesting direction/naming mismatch. Deployed data and API
have not been verified; no API source or SQL Server runtime is available here.

See RESEARCH_REVIEW_2026-09-30.md. Requested endpoint queries/procedures and response
mapping. At that point, scripts retained the September 29 contract. Experimental
drafts and the superseded unsent message were later removed during cleanup.
No database/API deployment or new ZIP was made for that research review.

---

# Latest continuation — API closure compatibility, September 29, 2026

Client told Ade to keep the old UPR_CLOSURE table because their API uses it.
This supersedes the September 23 rename. Main scripts, fresh DDL and fixtures
now use AncestorUPRID again; Level still stores descendant root depth. The
ancestor-path report displays ancestor root depth, including 0, without changing
stored data. Raw SELECT * by descendant keeps its original stored meaning.

Installer leaves existing AncestorUPRID closure tables alone. If only the prior
candidate UPRAncestry name exists, it restores AncestorUPRID in the existing
transaction and regenerates managed audit triggers. Both names together stop.
Audit registry alias normalization now points to AncestorUPRID; original JSON
is retained. Full script set must be installed together for prior candidates.

Client can test immediately with scripts/list_upr_ancestor_path.sql then
new test/check_descendant_level0.sql, @UPRID=207075, intended database selected.
No installer/loader needed for this test on the original API table. Test checks
original columns and compares report path/levels to independent ParentUPRID walk.
Prepared migration regressions preserve object ID/column order/rows/levels and
repeat install. Local static/schema/runner/Python checks pass; SQL Server runtime
is absent. No database/API deployment occurred. See CLIENT_CLOSURE_API_2026-09-29.md.
The then-current delivery ZIP was refreshed; its superseded unsent reply was
later removed during cleanup.

---

# Latest continuation — descendant level-0 query, September 28, 2026

Client screenshot filters DescendantUPRID=207075 and sees repeated Level 2,
while a root-ancestor filter includes Level 0. Stored Level is explicitly the
descendant's root depth under prior requirements; root ancestry can be present
while its row still shows the selected descendant's depth. Preserve that contract.
Asked optional clarification whether zero means root or selected record; no reply
received while implementing the root-level interpretation supported by prior work.

Added scripts/list_upr_ancestor_path.sql: read-only, selected database, @UPRID=207075,
uses ancestor self-row levels, supports both AncestorUPRID and UPRAncestry. Root
and selected self-link included; output describes each ancestor's own depth.
The raw SELECT * retains stored descendant levels. No database migration, new
persistent object or change to stored Level semantics. Loader edit is a comment.

Added integration assertions to check_closure_levels.py; actual SQL Server runs
remain pending. Extracted query/guard expressions passed 14 SQLite fixture checks;
static/schema checks and Python syntax passed. Prior unrelated working-tree changes
were retained. Existing delivery ZIP refreshed with new query, guide and draft.
See CLIENT_CLOSURE_LEVEL_2026-09-28.md. Its superseded unsent reply was later
removed during cleanup.

---

# Latest continuation — three-work delivery, September 24, 2026

User supplied the actual nine-column AuditLog screenshot and requested combining
this third change with the unsent search/key-display work. See
CLIENT_AUDIT_LAYOUT_2026-09-24.md and WORK_RESULTS_2026-09-24.md; these supersede
physical-layout statements in the older handovers below.

- Main physical dbo.AuditLog: AuditID INT identity, UPRID, EntityNameID,
  EntityRecordID, OperationType, ChangedBy, ChangedDate DATETIME2(3), OldValues,
  NewValues. Low-resolution screenshot; requested actual DDL text, not received.
- Explicitly disclosed new AUDIT_LOG_CONTEXT stores key/run/session/summary;
  AUDIT_LOG is now a read compatibility view with prior normalized fields/aliases.
- Installer handles legacy, normalized prior, and existing client layouts;
  archives old tables, preserves IDs/context, and rolls back unsafe conversions
  or unmapped entity IDs. Generated triggers/loader write main and context together.
- Updated diagnostic/report/test consumers. Existing client rows with unrecorded
  keys report that fact; metadata is not guessed. Diagnostic account matching now
  follows the nontruncating normalization used by the search work.
- Added check_audit_layout.py regression and runner phase 22; depends on prior
  repository revision fce184f. Tests are prepared, not executed against SQL Server.
- Current ZIP is refreshed in place with all three guides and combined results.
  CLIENT_MESSAGE_2026-09-24.txt is one unsent client draft explaining all three.
- No database runtime/connection has been supplied; no deployment or runtime
  acceptance claims. Continue from latest scripts, not the historical notes below.

---

# Latest follow-up — previous-delivery EntityKey feedback

The client asked why EntityKey appeared in the previous delivery and requested
an explanation of new script additions. They have not seen the new search work.
Updated `scripts/list_upr_audit.sql`: existing RecordKey columns show labelled
key values by default; appended `@RawRecordKey=1` restores raw JSON. Stored audit
keys, registry IDs, schema and history are unchanged. Added meaning/why/design
notes in `CLIENT_AUDIT_KEY_UPDATE_2026-09-24.md`, including an explicit inventory
of new search objects and parameters. `CLIENT_MESSAGE_2026-09-24.txt` is the
prepared combined client message; it has not been sent externally.

The quoted feedback contained no actual displayed value. Asked whether the
client meant JSON EntityKey or negative EntityRecordID; the prepared explanation
covers both. Added audit-report regressions to `test/check_audit_runs.py`.
Database execution remains pending; retain that limit in client communications.
The current ZIP is refreshed in place to include both guides and the new report.

---

# Current continuation — September 24, 2026

User supplied UPR_SearchSpecificationv2.docx, requested a comparison with the
current project/previous session, then authorized updating the existing search
script. See `UPR_SEARCH_GAP_ANALYSIS_2026-09-24.md` for the baseline review and
`CLIENT_SEARCH_UPDATE_2026-09-24.md` for the implemented SQL contract and limits.

- Updated `scripts/search_upr_master.sql` in place: same search procedure and
  default REPORT interface, new GRID/JSON modes and `usp_UPR_Property360`.
- Added missing lookups, all-linked-address matching, bounded fuzzy candidates,
  role-aware owner matching, pagination, and explicit authorized UPR scope for
  Portal modes. The API must derive permissions; no API app exists in this repo.
- Loader/listing preserve long numeric accounts. Loader stops for reconciliation
  when current source-linked accounts show the old truncation or a changed
  formatting normalization; it does not repair those persisted mappings blindly.
- Loader adds source-qualified PARCEL_ID links, preserving missing-parcel rules.
- Current ZIP refreshed in place under its existing September 23 filename,
  including the new guide, search assertions and updated SHA-256 manifest.
- Static/schema/runner checks and T-SQL parsing pass. New behavioral integration
  assertions are prepared, not executed: no Docker/sqlcmd/SQL Server is available.
  Asked user for a disposable instance or confirmation they will run SSMS tests;
  no connection has been provided in this session.
- SQLFluff was installed only under /tmp for parsing; do not assume it persists.
- SQL changes remain a test candidate. Existing September 23 checks and the new
  search suite need actual SQL Server execution before database acceptance.

---

# Current continuation — September 23, 2026

The September 17 review is implemented in the working tree. A subsequent client-eye
review corrected runner reset defaults, Condo parcel lookup, closure audit identity,
report output size, and blank-unit key collisions. Read
`CLIENT_REVIEW_FEEDBACK_2026-09-23.md`; the ZIP was refreshed in place. Read
`CLIENT_UPDATE_2026-09-23.md` for the current contract, migration order and limits.
The dated handover below describes the prior version and its historical tests.

- Review source: root `Reviewsin Sept17_Run.docx`, including eight screenshots.
- Correct overlap inventories: 00050037 -> 3 Buildings/3 Units; 00261025 -> 3/3.
  Preserve 00050048 -> 7/7 and 00272520 -> 4/4 in the document fixtures.
- New installer migrates schema and audit history atomically; run it before the
  new loader. Physical audit table is AUDIT_LOG, with EntityID FK to
  REF_ENTITY_IDENTIFICATION, numeric record identity, live/original UPR IDs,
  old/new JSON and retained run metadata. AuditLog is a compatibility read view.
- Original audit data remains in AuditLog_PreSept17; removed Condo name/parcel
  values are archived in UPR_CONDO_LEGACY. Closure uses UPRAncestry.
- New duplicate repair retains MA IDs for unambiguous blank source pairs;
  unsafe existing pairs remain with a review entry. Both source links remain.
- Static checks pass. No SQL Server integration execution has occurred for this
  update: this workspace has no Docker, sqlcmd or SQL Server runtime. A question
  about a disposable test instance was sent to the user; no answer yet.
- `test/check_sept17_review.py` runs the actual fdba4d0 baseline and the new
  migration; it is phase 20 of `test/run_local_it.sh`.
- Current candidate package: archive/deliveries/UPR_Corrections_2026-09-23_Review_Update.zip.
  Do not call it database-validated until the updated integration suite passes.

---

# UPR session handover - September 16, 2026

This file carries the project context into a new workspace. Read it together
with `CLIENT_FIX_2026-09-16.md` and `CLIENT_REVIEW_2026-09-16.md` before continuing.
It summarizes the work; it is not a transcript or confirmation of production
acceptance. Later instructions from the user take precedence.

## Latest client clarification (September 16, after handover)

The client clarified that SDAT record 22265 was a system-design example and is
not in the current 50,000-row incoming file. Obtaining that record is no longer
an acceptance prerequisite for this delivery. Verify generic account/address/
Unit grouping against the actual incoming file; the earlier example fixtures
remain regression evidence only. The loader contains no special-case branch
for record 22265 or account 00255115.

The client's screenshot reports missing AuditLog columns RunID, SessionID,
OldValues and NewValues at lines matching the current loader. The current audit
installer adds all four columns and must complete in the same target database
before loading. The screenshot does not establish whether installation was
omitted, failed or targeted another database. The loader's prerequisite check
does not prevent these same-batch column compilation errors.

The client also reports adding UPR_CLOSURE.LevelNO. The current loader maintains
[Level], not LevelNO. Obtain the added column's type, nullability, default and
intended meaning before changing its handling; a required column without a
default could block closure inserts. This is separate from the shown audit
errors. No SQL changes or new integration run were made for this diagnosis.

The moved workspace currently lacks the reviewed ZIP and docs directory listed
below. Do not assume those ignored artifacts were transferred.

## Moving the project

1. Copy the entire SQL project folder to the new workspace, including hidden
   files such as `.git` and `.cursor`, the `docs` directory, and the current ZIP.
2. Keep this file at the project root. Open that copied folder as the workspace.
3. Start the next conversation with the prompt at the end of this file.

Do not rely only on a Git clone: `.gitignore` excludes `docs` and `*.zip`, so
those files need copying separately if you use Git to transfer the source.
This handover file was created after commit `668c736` (`update`); include it
explicitly if it has not been committed when you transfer the repository.

The original workspace was `/home/user/work/SQL`. Paths below are relative so
the new workspace can be anywhere. The two latest client attachments have been
copied into `docs/client_examples/`; the new workspace does not need access to
the old Downloads folder. Their copied bytes were verified against the originals.

## Task and current status

This is a SQL Server project loading MasterAddress (MA) and SDAT into the
hierarchical UPR model. The user asked to continue work from a stopped Claude
session, apply successive client corrections, verify the results, prepare
client messages and delivery files, and review the work from the client's view.

The reviewed scripts are implemented and tested locally. The latest delivery
is `UPR_Corrections_2026-09-16_Reviewed.zip`, containing eight files:

- `scripts/install_upr_audit.sql`
- `scripts/load_upr_master.sql`
- `scripts/list_upr_audit.sql`
- `scripts/diagnose_upr_accounts.sql`
- `scripts/list_upr_hierarchy.sql`
- `test/run_test_and_results.sql`
- `CLIENT_FIX_2026-09-16.md`
- `CLIENT_REVIEW_2026-09-16.md`

The user asked to remove old files. Seven superseded delivery ZIPs and four
dated correction guides were removed; old guides were also removed from the
current ZIP. Documentation links now point to the current guide. Keep that
cleanup: do not recreate the superseded deliveries. Source, tests and reference
documents remain. This handover is for the developer workspace and is not added
to the client ZIP.

The package is ready for the client's database checks, not unconditional final
acceptance. No deployment or successful production/client run was established.
Do not claim the original account-classification failure was reproduced from
the screenshots alone.

## Client requirements and implemented behavior

### Shared MA/SDAT accounts

The client reported account `00255115` became a Condo despite MA containing
multiple Multifamily addresses. They asked for MA-aware staging and suggested
MA-first processing with duplicate SDAT exclusion as a fallback.

Implemented strategy: MA determines classification first. A valid MA
MultiFamily/Apartment row plus two or more distinct normalized MA street
addresses establishes one Complex for the account. Valid rows on that account
join the Complex, including mixed MA types and SDAT rows. City/ZIP differences
alone do not establish a multi-address Complex.

For other shared accounts, SDAT inherits a unique matching MA group, preferring
full-address matches, then street-address matches, then an MA Condo group.
Unmatched/ambiguous shared records require review rather than defaulting to
Condo. SDAT-only accounts retain their Condo route.

Overlapping SDAT records are retained, including source links and details; the
blanket-drop fallback was not adopted. An eligible SDAT record without a real
CondoUnit may still create an unnamed Unit under the existing Unit rules.

A single source-linked, unnamed existing Condo root can be corrected to Complex
in place when its structure is compatible. Root, Building and Unit IDs are
preserved; direct Units are reparented to their Buildings. Named Condos,
competing roots and incompatible structures require review; the loader avoids
creating another competing hierarchy for those Complex accounts.

### Missing Parcel numbers

The client's explicit instruction: do not write Review_Q when the only issue
is missing Parcel, including after the record is processed.

Valid MA and SDAT records now load without parcel-only reviews. NULL, blank,
all-zero and recognized text placeholders normalize to NULL. Missing accounts,
invalid required addresses and other actual rejection reasons still require
review. Historical `MISSING PARCELID` entries remain with their existing status;
they are neither deleted nor automatically closed. The reason remains in the
schema for historical compatibility.

### Source values and hierarchy

- Every incoming row needs an account; missing account means Review_Q and no UPR.
- Numeric account formatting merges `255115` and `00255115` as `00255115`.
- Do not invent names, owner values, State, ZIP or Unit numbers from source IDs.
- Real incoming Unit/CondoUnit values are preserved. Eligible blank MA Units
  use `N/A`; eligible blank SDAT Units retain NULL. Do not introduce MA-/SD-ID
  labels. Duplicate real Unit numbers merge only within the same Building.
- Missing source Building and Complex names stay NULL. Screenshot labels such
  as "Building B" and "Building C" are annotations, not source names.
- Addresses live in ADDRESS and UPR_ADDRESS. Required Contact links are present;
  source-less organization names may remain NULL.
- Closure contains every ancestor/descendant path and self-link. `Level` is the
  descendant's depth from its root, matching report LevelNo: 0, 1, 2, etc.
- Closure is refreshed by the loader, including after reparenting. Immediate
  closure-maintenance triggers have not been implemented. Cycles reject the run.

### Row-change reporting

The client wanted database changes visible as rows for each run/update, without
having to understand audit internals. The installer enables triggers on 22 UPR
model/reference tables. Before/after row values, RunID and session are recorded.
UPR_LOAD_RUN retains completed, failed and empty runs. Manual changes outside a
load are also reported. `list_upr_audit.sql` creates `dbo.usp_UPR_AuditReport`,
showing runs, row events and changed fields.

An unchanged rerun records a run and summary but no business changes. Failed
transactions roll back their row events; the failed run metadata remains.
History before audit installation cannot be recovered. Existing audit history
is preserved. Run the loader outside an existing transaction.

### Coordinate defect found during client-perspective review

The earlier script independently used MAX(X) and MAX(Y), combining coordinates
from different source rows. At 11215 OAK LEAF DR this created `(1313917, 500144)`,
which appears in no supplied MA row. The old test checked counts and relationships
but missed this field-level mismatch. The new assertion reproduced the failure.

The reviewed loader selects both components from one source row: prefer a
complete pair, then the lowest source ID. Partial pairs keep a NULL component.
These are representative address coordinates; individual MA coordinates stay
in the source table. Existing coordinates are repaired only for the identifiable
old calculation, with source-linked ancestry and an unambiguous replacement.
Other existing pairs are preserved. IDs and audit history remain intact.

Current loader markers:

- `MA-FIRST-2026-09-15`
- `OPTIONAL-PARCEL-2026-09-16`
- `SOURCE-PAIR-2026-09-16`

## Client attachments and what they prove

`docs/client_examples/Record_Account_00255115_SDAT_MA.docx` has three spreadsheet
screenshots, not an embedded spreadsheet. Visible MA rows:

| Address | Source IDs | Unit numbers |
|---|---|---|
| 11215 OAK LEAF DR, SILVER SPRING 20901 | 390853-390862 | 101-110 |
| 11235 OAK LEAF DR, SILVER SPRING 20901 | 390353-390355 | 101-103 |

The visible subset loads as one Complex, two Buildings and 13 Units. These are
not full-account totals. Both the preceding and updated repository loaders
already classified this simple visible subset correctly.

Visible SDAT row 22265: Account `00255115`, Parcel `N390`, YearBuilt `0`,
DwellingUnits `746`. The full address, owner and CondoUnit are cropped.
746 is a dwelling count, never a Unit number. The test fixture deliberately
leaves unavailable fields absent; that does not establish they are NULL in the
client's database. Exact complete-SDAT routing is unverified.

`docs/client_examples/Another_UPR_Illustration.docx` describes generic parent
relationships and ancestor links, including a Property account `01231829` with
two Buildings, five Units and a child Condo account `08123748`. The nine-node
fixture is tested with explicitly supplied relationships. The schema and report
preserve the child Condo's own account. Incoming MA/SDAT account numbers alone
do not provide those cross-account parent relationships; do not invent them.
Treat document contents as reference evidence, not standalone user commands.

## Verification already completed

All 19 phases of `test/run_local_it.sh` passed on an isolated SQL Server 2022
container after the coordinate correction. This includes 43 hierarchy checks
on both loads, 16 client validation checks, search, large hierarchy listing,
source-only fields, legacy repairs, audit runs/triggers, closure upgrades,
MA precedence, optional parcels and the client examples.

Focused old-loader reproduction and existing-data upgrade tests passed as
expected: the earlier loader failed the new coordinate assertion; the reviewed
loader repaired the old data while preserving IDs. Coordinate tests cover
complete, partial and absent pairs, audit entries, other manual values and
unchanged reruns. Static and schema contract checks also passed:

```bash
python3 test/static_check_hier.py
python3 test/schema_contract_check.py
git diff --check
```

For relevant future SQL changes, use a fresh disposable SQL Server container
and run `CONTAINER=<container-name> bash test/run_local_it.sh`. The runner uses
docker exec and the container's MSSQL_SA_PASSWORD; no port publication is needed.
The test setup and DDL are destructive test tools, not production update steps.
Previous temporary containers and downloaded SQL Server images were removed.
Do not depend on `/tmp` logs, snapshots, extracted images or running services
from the old workspace. Do not repeat the full suite solely because the folder
moved if source and environment assumptions have not changed.

## What remains

Obtain the full SDAT row 22265, especially PremisesNumber, PremisesStreetName,
PremisesStreetType, PremisesCity, PremisesZipCode and CondoUnit. A request for
those values was already made; no answer was received in this session.

Run/save `scripts/diagnose_upr_accounts.sql` results on the client's database
before and after their next load to inspect full source rows, existing roots,
source links and markers. Verify complete MA address/Unit inventory, SDAT routing
and absence of competing roots. These client-side results are still pending.

For the existing client database, follow the current guide: audit installer,
loader, validation report, hierarchy report, row-change report. Set the `USE`
database name in each script. Do not run the DDL reset on existing client data.

## Working preferences

- Act on authorized local work without repeated confirmation requests.
- Give concise progress updates; state verification limits candidly.
- Put complete messages intended for the client in a plain fenced code block,
  per `.cursor/rules/client-copyable-messages.mdc`.
- Do not send client messages externally; prepare text for the user to send.
- Do not spawn subagents unless the user or applicable instructions request it.
- Preserve unrelated user changes; inspect current Git state before editing.
- Keep the single reviewed delivery ZIP current if deliverable scripts change.

## Starter prompt for the new workspace

```text
Continue the UPR SQL project from the previous workspace. First read
SESSION_HANDOVER.md, CLIENT_FIX_2026-09-16.md, CLIENT_REVIEW_2026-09-16.md,
and the applicable repository instructions. Inspect the current Git state.

Treat the handover as saved project context. The reviewed package is
UPR_Corrections_2026-09-16_Reviewed.zip. The local regression suite passed,
but complete client-side verification of account 00255115 is still pending.
Do not recreate deleted old deliveries or reset existing client data.

Briefly confirm the implemented behavior and remaining client-data check,
then continue with my next instruction.
```
