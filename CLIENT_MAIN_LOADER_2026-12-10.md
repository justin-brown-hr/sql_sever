# December 10 R19 — your answers of 12/10

Send **UPR_Main_Loader_2026-12-10_R19.zip**. R19 replaces R18. It applies your 12/10
answers to the questions in section 5 of the R17 guide.

1. `load_upr_master_2026-12-10_R19.sql`: main loader (changed).
2. `report_condo_unit_ind_2026-12-10.sql`: statistics report (Condo check changed).
3. `upr_layout_2026-12-10.sql`, `check_upr_client_schema_2026-12-10.sql`,
   `list_upr_hierarchy_2026-12-10.sql`, `search_upr_by_address_2026-12-10.sql`,
   `demo_upr_property360_2026-12-10.sql`: the same as in R18, renamed only. No layout
   change.

## 1. What changed from R18

| Your answer | R19 |
|---|---|
| MA Condo rows with a blank Unit value: "It should be treated as property." | An MA Condo row without a Unit value is loaded as **Property → Building**, property type CONDO, `CondoUnitInd = 0`, no Unit. An SDAT row of the same account without CondoUnit is loaded the same way. MA rows with a Unit value stay Units of the Condo. |
| "For MA follow the LUCategory only and determine entity. Unless there is CNUMBER." | An SDAT row without CondoUnit, whose account is not in MA, at the street address of an MA record of another account: **takes that MA record's property type** (from its LUCategory), `CondoUnitInd = 0`. It keeps its own record (account, owner, parcel) and is not joined to the MA record. At a C Number Building address the C Number rule applies, as in R17. |
| Property type UNKNWN for flagged Properties: "Yes" | No change. |
| "All SDAT with CondoUnit value go as Condo else property" | No change. |

All records in R19 (**bold** = new):

| Record | R19 |
|---|---|
| MA record with a Unit value, or not a Condo | As MA says: LUCategory and C Number grouping. Never flagged. |
| MA Condo row without a Unit value | **Property → Building, type CONDO, not flagged.** R17/R18: a Unit with no unit number. |
| SDAT row whose account is in MA | Joins the MA parent and follows its LUCategory. Never flagged. |
| SDAT row whose account is an MA Condo, no CondoUnit | **Property → Building, type CONDO, not flagged.** It shares the Property of an MA row of that account at the same address that has no Unit value. R17/R18: a Unit with no unit number. |
| SDAT row, account not in MA, at a C Number Building address | A Unit of that Building, as in R17. |
| SDAT row, account not in MA, CondoUnit present | Condo → Building → Unit, as before. This also applies when an MA record at the same address has another type. |
| SDAT row, account not in MA, no CondoUnit, MA has its street address under another account | **Property → Building, type of that MA record, not flagged.** |
| The same, but the MA records at that address have different types | Property → Building, type UNKNWN, `CondoUnitInd = 1` (counted, section 4). |
| SDAT row, account not in MA, no CondoUnit, no MA record at its street address | Property → Building, type UNKNWN, `CondoUnitInd = 1`, as before. |

"Same street address": the street address as the loader compares it for SDAT matching,
and the same 5-digit ZIP when both rows have a ZIP.

`CondoUnitInd`:

| Value | Meaning |
|---|---|
| 1 | SDAT record without CondoUnit, account not in MA, no MA record at its street address (or MA records of different types there), not at a C Number Building |
| 0 | Any other Property the loader wrote |
| NULL | Property loaded before R16 and not written since |

## 2. One account, a Condo and a Property

An MA Condo account with some rows with and some without a Unit value now gets two
records: a Condo with the numbered Units, and a Property for the rows without. The same
holds when an SDAT row of an MA Condo account has no CondoUnit. This follows from your
answer. Tell us if you want those rows handled differently.

Every Condo, MA or SDAT, now has numbered Units only. The Condo check expects 0 for both
kinds.

## 3. Running it

- **Fresh schema:** run `upr_layout_2026-12-10.sql` (edit `USE`; it drops and recreates
  the UPR tables), then the loader (edit `USE`). Messages must show
  `UPR MAIN LOADER 2026-12-10 R19` and `Record layout check passed.`
- **Database already loaded with R18:** run R19 on it. If it was loaded with R17, first
  run the rename from the R18 guide:
  `EXEC sp_rename N'dbo.PROPERTY.CondoUnitNullFlag', N'CondoUnitInd', N'COLUMN';`
  R19 then changes earlier records in place:
  - An MA Condo account with no Unit value on any row becomes a Property **in place**.
    It keeps the same UPRID, address, owner and source links. Its blank Unit is
    removed, as on a fresh load.
  - An SDAT row that now takes the type of the MA record at its address: the flag is
    cleared and the type UNKNWN is replaced.
  - **An account with numbered Units and rows without a unit number under one Condo**
    is not changed. The R19 result needs a second record (the Property) for that
    account, and R19 does not split an existing record. The Condo goes to Review with
    "CondoUnit changed the Condo/Property type of a loaded record that cannot be
    converted safely". The Condo check lists it as `MA Condo with a blank Unit (earlier
    load; see review)`. A fresh load gives the R19 result for these accounts.
  - Results lines: `Existing Condos converted to Property (no unit numbers)`,
    `Flag set or cleared, or UNKNWN type set from MA, on existing Properties`,
    `Type changes sent to review`.
- **Database loaded with R16:** rename the column as above. MA Condo accounts that R16
  made Properties stay Properties (R19's rule), and their flag is cleared.
- **Database loaded with R15 or earlier:**
  `ALTER TABLE dbo.PROPERTY ADD CondoUnitInd BIT NULL;`

Review rows for a type change now name the source of the rows. MA rows show
`IncomingSourceSystem = ADDRESS_MASTER` and `MA_Account`. Before R19 these rows always
showed KDAT and `SDAT_AccountNumber`.

## 4. Statistics

New lines:

- `of these: account not in MA, type from the MA record at the same address: Property, not flagged`
- `of which: MA records at the same address differ in type` (part of the flagged line)
- `MA Condo rows without a unit number, loaded as Property`
- `SDAT rows on an MA Condo without CondoUnit, loaded as Property`

Renamed:

- `Flag set or cleared, or UNKNWN type set from MA, on existing Properties`
- `Existing Condos converted to Property (no unit numbers)`
- `Properties converted to Condo (unit number now present)`
- `MA Condos without a numbered Unit (expected 0)` and
  `MA Condo Units without a unit number (expected 0)`, which were "information" before.
  After a fresh load both are 0. After an upgrade they count the accounts sent to review
  (section 3).

The report's section 5 changes in the same way.

**Expect fewer flagged Properties.** Your R17/R18 results list, among the flagged rows,
`Street address in MA: Yes, under another account`. That count is an upper bound for
the rows R19 no longer flags: R19 also requires the ZIP to agree, and it skips C Number
addresses and addresses where the MA types differ. In our 110,000-row test, the flagged
count fell from 2,006 to 6.

## 5. Still open

The update-script decisions (section 6 of the R16 guide, `CLIENT_MAIN_LOADER_2026-12-01.md`)
and the 11/17 sample-account query (section 5 of that guide).

## Verification

SQL Server 2022 CU27, your 12/9 layout, synthetic data:

- Test rows for each answer: an MA Condo account without Unit values; one with and
  without; SDAT rows at an MA address of another account (Single Family, Condo, two
  types, another ZIP); an SDAT row with CondoUnit at an MA Condo address; a C Number
  Building address. All load as in section 1, and the statistics and the report agree.
  Reruns write nothing.
- Every MA record is placed as R15 placed it, except the 4 MA Condo rows without a Unit
  value in the test data. Those are now Properties at the same address and account.
- Databases loaded with R15, R16 and R17 (R17 with the old column name, then the
  rename), then run with R19: in place, the same as a fresh R19 load. The exceptions
  are the accounts sent to review (3 in the test data, 4 after R15) and a C Number row
  loaded earlier elsewhere (R15, R16; not moved, as since R11). Reruns write nothing.
- 100,000 MA and 110,000 SDAT rows on our slow test server, one run each:
  - First load: 29 minutes. R17 took 28 minutes in the same session.
  - Rerun: 5 minutes, nothing written. Report: 4 seconds.
  - In this data, 2,000 SDAT-only rows without CondoUnit are at the street address of
    an MA Single Family record of another account. R17 flagged them. R19 gives them type
    SF and does not flag them, so 6 flagged rows remain instead of 2,006.
  - A copy loaded with R17, renamed, then run with R19: 6.5 minutes. It updated those
    2,000 Properties in place (flag cleared, type set). It sent the one Condo with
    numbered Units and a blank MA row to review. A second run took 5.5 minutes and wrote
    nothing.

Not yet run on your database.
