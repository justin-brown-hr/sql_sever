> **R19 (December 10, 2026, [CLIENT_MAIN_LOADER_2026-12-10.md](CLIENT_MAIN_LOADER_2026-12-10.md))
> applies your 12/10 answers**: MA Condo rows without a unit number are Properties, and an SDAT row
> without CondoUnit takes the type of the MA record at its address. Where R19 differs from this
> guide, R19 applies. R18 ([CLIENT_MAIN_LOADER_2026-12-09.md](CLIENT_MAIN_LOADER_2026-12-09.md)) renamed
> `PROPERTY.CondoUnitNullFlag` to `CondoUnitInd`; read the old name as the new one. Use the R19 files.

# December 3 R17 — CondoUnitNullFlag for SDAT records only

Send **UPR_Main_Loader_2026-12-03_R17.zip**. R17 replaces R16.

1. `load_upr_master_2026-12-03_R17.sql`: main loader (changed).
2. `report_condo_unit_null_flag_2026-12-03.sql`: read-only statistics report (changed).
3. `upr_layout_2026-12-03.sql`, `list_upr_hierarchy_2026-12-03.sql`,
   `search_upr_by_address_2026-12-03.sql`, `demo_upr_property360_2026-12-03.sql`,
   `check_upr_client_schema_2026-12-03.sql`: the same as in R16, renamed only.

## 1. What changed from R16

The CondoUnit rule now applies to SDAT records only. MA records load exactly as they
did before R16: by their LUCategory, and by C Number grouping. An SDAT record that has
a similar MA record follows that MA record's C Number grouping or LUCategory, and is
never flagged.

R16 changed MA records in two ways. R17 withdraws both:

- **MA Condo account with no unit number on any row.** R16 made it a Property, flagged
  when an SDAT row joined it. R17 loads it as a Condo again.
- **Row without a unit number under an MA Condo** (an MA row, or an SDAT row of that
  account). R16 gave it no Unit. R17 gives it a Unit with UnitNumber NULL, as R15 and
  earlier did.

| Record | R17 |
|---|---|
| MA record, any LUCategory, C Number groups included | As MA says. Never flagged. Same as R15. |
| SDAT row whose account is in MA | Joins the MA parent and follows its LUCategory. Never flagged. |
| SDAT row, account not in MA, at the street address of a C Number Building | A Unit of that Building with its own account, owner and parcel. Unit number = CondoUnit, or none if CondoUnit is blank. Never flagged. **New:** R16 made the blank ones flagged Properties. |
| SDAT row, account not in MA, CondoUnit present, no C Number Building at its address | Condo → Building → Unit |
| SDAT row, account not in MA, **no CondoUnit**, no C Number Building at its address | **Property → Building, CondoUnitNullFlag = 1** |

"Similar MA record" in R17 means the same account, or a C Number Building at the same
street address (same validation as before: one Building, ZIP agrees, address not used
by another MA account). An MA record of a **different account that is not a C Number**
at the same street address does not change the SDAT row; see section 5.

## 2. Condo unit numbers

- **Condos created from SDAT alone** always have unit numbers. Without a CondoUnit the
  record is a flagged Property, so the expected count of problems is 0.
- **MA Condos** take their unit numbers from MA's Unit column (or the CondoUnit of SDAT
  rows on the same account). Where that is blank, the Unit has no unit number, as
  before R16.

The loader results and the report show the two kinds separately:

- `SDAT-only Condos without a numbered Unit (expected 0)`
- `SDAT-only Condo Units without a unit number (expected 0)`
- `MA Condos without a numbered Unit (MA LUCategory; information)`
- `MA Condo Units without a unit number (blank in MA/SDAT; information)`

The MA counts and the list below them are for your information. Tell us if MA Condo
rows without a Unit value should be handled differently.

## 3. Running it

- **Fresh schema:** run `upr_layout_2026-12-03.sql` (edit `USE`; it drops and recreates
  the UPR tables), then the loader (edit `USE`). Messages must show
  `UPR MAIN LOADER 2026-12-03 R17` and `Record layout check passed.`
- **Database already loaded with R16:** run R17 on it. No layout change is needed.
  - MA Condo accounts that R16 made Properties become Condos again **in place**, with
    the same UPRID, address, owner and source links.
  - Rows R16 left without a Unit get their Unit, and their source link moves to it.
  - Anything that cannot be converted safely goes to Review.
  - Results line: `Properties converted to Condo (flagged, or R16 MA Condo)`.
  - One exception: an SDAT row without CondoUnit that R16 loaded as a flagged Property
    at a C Number Building address **stays that flagged Property**. An already loaded
    record is never moved to another parent; this is the rule since R11. The C Number
    grid lists it as `LOADED_ELSEWHERE`. A fresh load places it under the Building.
- **Database loaded with R15 or earlier:** first run
  `ALTER TABLE dbo.PROPERTY ADD CondoUnitNullFlag BIT NULL;`, as in the R16 guide.

## 4. Statistics

As in R16, with one new line. The SDAT rows without CondoUnit now split into:

- `of these: rejected to Review_Q`
- `of these: account in MA, follow MA (not flagged)`
- `of these: account not in MA, at a C Number Building address: Unit, not flagged` (new)
- `of these: account not in MA, loaded as flagged Property`

The flagged statistics still include `Street address in MA: Yes, under another
account`. Those are the rows the question in section 5 is about.

## 5. Still open

- **SDAT row at the address of an MA record of another account (not a C Number).**
  Today it is not joined to that MA record: with CondoUnit it is its own Condo, without
  CondoUnit a flagged Property. Should it follow that MA record too? If yes, how:
  - (a) join that MA record's Property or Condo, so two accounts share one parent, or
  - (b) keep its own record, but take the type from that MA record's LUCategory and
    clear the flag?

  When several MA accounts share the address, we would send the row to Review.
- **Update script:** the rerun table and the eight decisions in section 6 of the R16 guide
  (`CLIENT_MAIN_LOADER_2026-12-01.md`) still apply.
- **Please confirm:**
  - Property type of flagged Properties is UNKNWN (SDAT has no land use).
  - An SDAT-only account with some rows with and some without CondoUnit gets a Condo and
    a flagged Property.

## Verification

SQL Server 2022 CU27, the 11/17 layout plus CondoUnitNullFlag, synthetic data:

- Every MA record in the tests is placed exactly as R15 placed it (R15's StreetSuffix
  regressions aside). On the standard test data, R17 equals R15 except SDAT-only
  accounts without CondoUnit, which are flagged Properties; none of them is in MA.
- C Number test data: an SDAT row without CondoUnit at a C Number Building is a Unit
  of that Building, with no unit number, its own account, owner and parcel, and its own
  Unit (not shared with an MA row). Reruns write nothing.
- A database loaded with R16, then run with R17, gives the same result as a fresh R17
  load, except the C Number case in section 3. The same holds for a database loaded
  with R15. Reruns write nothing.
- The SDAT rule, statistics, later CondoUnit and MA changes and the R16 corrections:
  all checks pass.
- 100,000 MA and 110,000 SDAT rows on our slow test server, one run each. These timings
  were measured on December 2, before the C Number change; the test data has no C Number
  groups, so that change does not affect them:
  - First load: 26 minutes. R16 took 24 minutes in the same session and 26 minutes
    on December 1, so the difference is run-to-run variation.
  - Rerun: 4.5 minutes, nothing written.
  - An R16-loaded copy run with R17: 4.5 minutes. It added one Unit, the blank MA Unit
    that R16 had dropped. A second run wrote nothing.
  - Report: 3 seconds.
  - 2,006 flagged Properties and 10,002 Condos. Every SDAT-only Condo has numbered Units.

Not yet run on your database.
