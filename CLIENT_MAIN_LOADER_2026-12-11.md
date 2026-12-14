> **WITHDRAWN on December 14, 2026 at your request** ("Process should remain as previous rules ...
> We have resolved all issues with MA"). Do not run R20. **R19 remains the current release**
> ([CLIENT_MAIN_LOADER_2026-12-10.md](CLIENT_MAIN_LOADER_2026-12-10.md),
> `UPR_Main_Loader_2026-12-10_R19.zip`). This guide is kept only as a record of what was sent.

# December 11 R20 — one account, one record

Send **UPR_Main_Loader_2026-12-11_R20.zip**. R20 replaces R19. It applies your 12/11 review of the
R19 message. There is no layout change.

1. `load_upr_master_2026-12-11_R20.sql`: main loader (changed).
2. `report_condo_unit_ind_2026-12-11.sql`: statistics report (new section 5b).
3. `upr_layout_2026-12-11.sql`, `check_upr_client_schema_2026-12-11.sql`,
   `list_upr_hierarchy_2026-12-11.sql`, `search_upr_by_address_2026-12-11.sql`,
   `demo_upr_property360_2026-12-11.sql`: the same as in R19, renamed only.

## 1. What changed from R19

R19 could give one account two records: a Condo for its rows with a unit number, and a Property
for its rows without one. R20 does not.

| Your message of 12/11 | R20 |
|---|---|
| "An account with both kinds of rows in MA and SDAT must either be in Condo or Property NOT both." | **No account is both a Condo and a Property because some rows have a unit number and others do not** (one MA exception, section 3). An account whose rows include a unit number (MA `Unit` on an MA Condo row, or SDAT `CondoUnit`) is a Condo. Its rows **without** a unit number are **not loaded**; they go to Review. R19 loaded them as a second record of the account, a Property. |
| "If they have the same account number, I have to investigate that as a reality." | Those rows are the Review rows above: `ReasonForNoMatch = AMBIGUOUS_CANDIDATES`, `Decision` = "No unit number on an account that is a Condo ...". The Results count them (section 5). |
| "if MA record is Condo type and the Unit column is NULL or empty it should go to property. That is correct." | An MA Condo account with no unit number on any row is a **Property → Building, type CONDO**, not flagged. Its SDAT rows join that Property. When the account also has a unit number, the first row applies. |
| "The CondoUnit with value or Null issue is limited to SDAT only ... only flag CondoUnit = Null." | No change: `CondoUnitInd = 1` only on SDAT records without a CondoUnit. MA records are never flagged (`0`). |
| "Treat MA records based on LUCategory as per existing rules." | No change: MA records are placed by LUCategory and C Number. The only MA rows R20 treats differently are Condo rows without a Unit value on an account that is a Condo (Review, as above). |
| "What does the script do when MA records [have] NULL LUCategory?" | Section 2. One change in R20: such a record no longer gives a type to an SDAT row of another account at its address. |

**On your data.** You wrote that MA's LUCategory has no condominium type. The loader treats an
LUCategory that contains `CONDO`, or is exactly `C`, as Condo. If your MA has neither, no MA
record is a Condo, and the MA Condo rules above never apply. R20 then changes only one thing on
your data: **an SDAT-only account with some rows with a CondoUnit and some without**. R16–R19
loaded it as a Condo plus a flagged Property (your 12/10 answer 5). R20 loads the Condo and sends
the rows without a CondoUnit to Review, so that the account has one record. Please confirm this
(section 6).

## 2. MA records without LUCategory

A blank LUCategory, or the text `NULL`, counts as no LUCategory.

- The record is loaded when it has an account and a street address, like every MA record.
- It has no type of its own. It is never a Condo and never flagged (`CondoUnitInd = 0`).
- It is placed by its account and address, like every MA record:
  - Account is a Complex (MultiFamily or Apartment rows at two or more street addresses,
    C Number accounts included): it is part of the Complex.
  - Another MA record of the same account has the same full address: it shares that record's
    Property and type.
  - Otherwise: its own Property → Building, property type `UNKNWN`.
  - A `Unit` value makes it a Unit of that Building.
- SDAT rows of the same account follow it and are not flagged.
- **New in R20:** an SDAT row of another account at its street address does not take a type
  from it. If it is the only MA record there, the SDAT row stays a flagged Property (`UNKNWN`,
  `CondoUnitInd = 1`). R19 gave that row type `UNKNWN` without the flag. If another MA record
  at that address has a LUCategory, the SDAT row takes that record's type.

The Results show how many MA rows have no LUCategory, and how many of them became a Property of
type `UNKNWN` (section 5).

## 3. All records in R20

**Bold** = changed from R19.

| Record | R20 |
|---|---|
| MA record that is not a Condo, or an MA Condo row with a Unit value | As MA says: LUCategory and C Number grouping. Never flagged. |
| MA record without LUCategory | Section 2. |
| MA Condo account, no unit number on any row (no MA Unit value, no SDAT CondoUnit) | Property → Building, type CONDO, not flagged. Its SDAT rows join it. |
| **MA Condo account with a unit number: its MA or SDAT rows without one** | **Not loaded; Review.** R19: a second record (a Property). |
| SDAT row whose account is in MA, all other cases | Joins the MA parent and follows its LUCategory. Never flagged. |
| SDAT row, account not in MA, at a C Number Building address | A Unit of that Building. |
| SDAT row, account not in MA, CondoUnit present | Condo → Building → Unit. |
| **SDAT row, account not in MA, no CondoUnit, while other rows of the account have one** | **Not loaded; Review.** R16–R19: a flagged Property beside the Condo. |
| SDAT row, account not in MA, no CondoUnit, an MA record with a LUCategory at its street address | Property → Building, type of that MA record, not flagged. **MA records without LUCategory are not used.** |
| The same, but those MA records differ in type | Property → Building, type UNKNWN, `CondoUnitInd = 1`. |
| SDAT row, account not in MA, no CondoUnit, no MA record with a LUCategory at its street address | Property → Building, type UNKNWN, `CondoUnitInd = 1`. |

One case keeps the existing MA rule: an MA account whose own MA records have different
LUCategories, one of them Condo, gets a record per LUCategory as before (for example a Condo
and a Property). You wrote that MA has no Condo type, so this cannot occur in your data. If it
does, the Results line `Accounts with both a Condo and a Property in database (expected 0)`
counts it.

"Same street address" is unchanged from R19: the street address as the loader compares it, and
the same 5-digit ZIP when both rows have one.

| `CondoUnitInd` | Meaning |
|---|---|
| 1 | SDAT record without CondoUnit, account not in MA, no other row of its account has a CondoUnit, no MA record with a LUCategory at its street address (or MA records of different types), not at a C Number Building |
| 0 | Any other Property the loader wrote |
| NULL | Property loaded before R16 and not written since |

## 4. Running it

- **Fresh schema:** run `upr_layout_2026-12-11.sql` (edit `USE`; it drops and recreates the
  UPR tables), then the loader (edit `USE`). Messages must show
  `UPR MAIN LOADER 2026-12-11 R20` and `Record layout check passed.` A fresh load gives the R20
  result for every account.
- **Database already loaded with R18 or R19:** run R20 on it. If it was loaded with R17, first
  run the rename from the R18 guide:
  `EXEC sp_rename N'dbo.PROPERTY.CondoUnitNullFlag', N'CondoUnitInd', N'COLUMN';`
  - **Nothing is removed.** A record an earlier release loaded from rows that R20 does not load
    stays where it is:
    - R16–R19: the flagged Property beside the Condo of an SDAT-only account;
    - R19: the Property beside an MA Condo;
    - R17/R18: a Unit without a unit number in the Condo.
  - Each such record goes to Review once, with `Decision` = "Loaded by an earlier release from
    rows without a unit number on an account that is a Condo ...". The Condo check lists it
    (`Property of an account that is also a Condo (earlier load; see review)` or
    `MA Condo with a blank Unit (earlier load; see review)`). Remove or merge it after review,
    or reload from a fresh schema.
  - As in R19: an MA Condo account without any unit number becomes a Property in place (same
    UPRID), and an SDAT row that now takes its type from the MA record at its address has its
    flag cleared and its type set.
  - R19 database only: an SDAT row at an address whose only MA record has no LUCategory gets
    `CondoUnitInd = 1` again (section 2).
- **Database loaded with R16, R15 or earlier:** as in the R19 guide (rename the column; for R15:
  `ALTER TABLE dbo.PROPERTY ADD CondoUnitInd BIT NULL;`).

## 5. Statistics

New section `One record`:

- `MA Condo rows without a Unit value on an account that is a Condo: not loaded, review`
- `SDAT rows without CondoUnit on an account that is a Condo: not loaded, review`
- `Records an earlier release loaded from such rows: sent to review`
- `Accounts with both a Condo and a Property in database (expected 0)`

New section `MA LUCategory`:

- `MA rows without LUCategory (never a Condo, never flagged)`
- `of these: Property of type UNKNWN`

Renamed:

- `MA Condo accounts without any unit number: MA rows loaded as Property (type CONDO)`
- `SDAT rows without CondoUnit on those accounts, part of that Property`

The SDAT rows sent to Review are part of `SDAT rows without a CondoUnit`, line
`of these: rejected to Review_Q`. The report adds section `5b. Accounts with a Condo and a
Property (expected 0)` with the list of those accounts.

## 6. Questions

1. SDAT-only account with some rows with a CondoUnit and some without: R20 loads the Condo and
   sends the rows without a CondoUnit to Review (no second record). R16–R19 also loaded those rows
   as a flagged Property, as you confirmed on 12/10. Is Review what you want?
2. Still open: the update-script decisions (section 6 of the R16 guide,
   `CLIENT_MAIN_LOADER_2026-12-01.md`) and the 11/17 sample-account query (section 5 of that
   guide).

## Verification

SQL Server 2022 CU27, your 12/9 layout, synthetic data:

- Test rows for each case: an MA Condo account without any unit number; MA Condo accounts with a
  Unit value and a row without one (MA row, SDAT row); an MA Condo row without a Unit value on an
  account whose SDAT rows have CondoUnits; an SDAT-only account with and without CondoUnit; MA
  records without LUCategory, alone and next to a Single Family record at the same address. All
  load as in section 3, no account has both a Condo and a Property, and the statistics and the
  report agree. Reruns write nothing.
- Every MA record is placed as R15 placed it, except the MA Condo rows without a Unit value in the
  test data: 2 are now Properties at the same address and account (their accounts have no unit
  number), and 2 are not loaded (their accounts are Condos).
- Databases loaded with R15, R16, R17 and R19, then run with R20. The result is the same as a
  fresh R20 load except for the records an earlier release made from rows without a unit number
  (4 accounts in the test data). Those are kept and each is sent to Review once. Reruns write
  nothing.
- 100,000 MA and 110,000 SDAT rows on our test server, one run each:
  - First load: 33 minutes. R17 took 30 minutes in the same session (it took 28 minutes on
    12/10; timings on this server vary by about 10% between sessions).
  - Rerun: 6.5 minutes, nothing written. Report: 5 seconds.
  - One account in this data is an MA Condo with a blank MA row next to SDAT unit numbers. Its
    blank row went to Review; no account has both a Condo and a Property. The 2 MA rows without
    LUCategory became Properties of type UNKNWN. 6 flagged Properties, as in R19.
  - A copy loaded with R17, renamed, then run with R20: 8 minutes. It updated 2,000 Properties in
    place (flag cleared, type from MA, as in R19), kept R17's blank Unit of that Condo and sent it
    to Review once. A second run took 6.5 minutes and wrote nothing.

Not yet run on your database.
