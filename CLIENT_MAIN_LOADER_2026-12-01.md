> **Superseded by R17 (December 3, 2026,
> [CLIENT_MAIN_LOADER_2026-12-03.md](CLIENT_MAIN_LOADER_2026-12-03.md)).** The client
> confirmed that the CondoUnit rule applies to SDAT records only. Three statements below
> no longer hold:
> - Section 1, third table row: an MA Condo account without unit numbers stays a
>   **Condo**; it is not made a Property and not flagged.
> - Section 2: under an **MA** Condo, a row without a unit number gets a Unit with
>   UnitNumber NULL, as before R16. "No blank Units" holds for Condos from SDAT alone.
> - Section 1, second table row: at a C Number Building's street address, an SDAT row
>   without CondoUnit is a Unit of that Building with no unit number, not flagged.
>
> Sections 5 and 6 (corrections to R15, rerun table and update-script decisions) still
> apply.

# December 1 R16 — CondoUnitNullFlag, Condo unit numbers, statistics

Send **UPR_Main_Loader_2026-12-01_R16.zip**. R16 replaces R15; please do not use R15
(see section 5).

1. `load_upr_master_2026-12-01_R16.sql` — main loader.
2. `report_condo_unit_null_flag_2026-12-01.sql` — read-only statistics report.
3. `upr_layout_2026-12-01.sql` — the 11/17 layout with `CondoUnitNullFlag` in PROPERTY
   (and the four seed INSERTs fixed, as in R15).
4. `list_upr_hierarchy_2026-12-01.sql`, `search_upr_by_address_2026-12-01.sql`,
   `demo_upr_property360_2026-12-01.sql`, `check_upr_client_schema_2026-12-01.sql`.

## 1. SDAT condo records with no CondoUnit

- They load as **Property → Building** (no Unit), with **CondoUnitNullFlag = 1**.
  Owner, parcel, account, address and source links stay with the record.
- Every other Property the loader writes gets CondoUnitNullFlag = 0.
- Blank CondoUnit and the text `NULL` count as no value.

What counts as an "SDAT condo record" here:

| SDAT row | Result |
|---|---|
| Account not in MA, CondoUnit present | Condo → Building → Unit (or a Unit of its C Number Complex, as before) |
| Account not in MA, **no CondoUnit** | **Property, flag = 1** |
| Account in MA as Condo, but no unit number on any MA or SDAT row | **Property, flag = 1** |
| Account in MA with another land use, no CondoUnit | Follows MA as before, flag = 0 |

## 2. Condo records have unit numbers

Every Condo the loader creates has at least one Unit with a unit number, and no blank
Units are created under a Condo. CONDO itself has no unit column in the layout, so the
number is in `UNIT.UnitNumber`. The results list any Condo that breaks this, for
example one loaded by an earlier version.

## 3. Statistics

In the loader results: SDAT rows with and without CondoUnit, where the ones without
went (Review, MA, flagged), flagged Properties in this run and in the database, and
flagged records by ZIP/City, DwellingUnits, owner, parcel, and whether the same street
address is in MA under another account. The separate report gives the statistics at
any time, plus the list of flagged Properties.

## 4. Running it

Fresh schema: run `upr_layout_2026-12-01.sql` (edit `USE`; it drops and recreates the
UPR tables), then the loader (edit `USE`). Messages must show
`UPR MAIN LOADER 2026-12-01 R16` and `Record layout check passed.`

Existing database instead: run
`ALTER TABLE dbo.PROPERTY ADD CondoUnitNullFlag BIT NULL;` first. Condos with no unit
become flagged Properties **in place** (same UPRID); anything that cannot be converted
safely goes to Review. Properties loaded earlier keep flag NULL unless they are flagged
now. If R15 was loaded, please use a fresh schema (section 5).

## 5. Corrections to R15

- **StreetSuffix.** R15 added the MA suffix to every street number. For MultiFamily,
  Apartment and Condo rows that stopped SDAT units matching their C Number Building and
  turned a one-address MultiFamily Property into a Complex. R16 applies the suffix
  only to other land uses (for example Retail 822-A … 822-H).
- **Several suffixed MA addresses.** SDAT has only the bare number; R15 sent such rows to
  Review. R16 loads them as their own Property.
- **Duplicate Properties on rerun (all earlier versions).** When MA stopped making an
  account a Complex, every run added one more Property. R16 sends the change to Review
  once and adds nothing.
- **Rerun speed (all earlier versions).** A rerun on a large loaded database got stuck in
  two older statements. With R16 it finishes (see Verification).
- **Our explanation of your 11/17 samples.** The MA addresses in our examples
  (W OLD BALTIMORE, SCHOOL FIELD, 23200 SHILOH CHURCH, MC AULIFFE) were test data, not
  your data. To see the real cause, please send the result of:

```sql
SELECT 'SDAT' AS Source, AccountNumber, PremisesNumber, PremisesDirection, PremisesStreetName, PremisesStreetType, CondoUnit
FROM dbo.SDATIncomingTableX1 WHERE AccountNumber IN ('00017886','00016905','00016984','00017580','00227620','01876952');
SELECT 'MA' AS Source, Account, StreetNumber, StreetSuffix, StreetName, StreetType, StreetSuffixDirection, LUCategory
FROM dbo.MAIncomingTableX1 WHERE Account IN ('00017886','00016905','00016984','00017580','00227620','01876952');
```

## 6. Update script — what a rerun does today

Measured on R16: load, change the source, run again.

| Change in SDAT / MA | Rerun today |
|---|---|
| New record | Added |
| CondoUnit filled or removed | Converted in place, or Review if the Unit is already numbered |
| Account of a flagged Property now in MA (same address) | Same Property kept, flag cleared |
| Complex no longer a Complex in MA | Review, nothing changed |
| Owner | **Not updated** |
| Parcel | New parcel identifier added; PROPERTY.Parcel **not updated** |
| YearBuilt, coordinates, land use / property type | **Not updated** |
| Street number or ZIP changed in MA and SDAT | Second Building added; the old one stays |
| Unit number changed (MA Unit or SDAT CondoUnit) | **Not updated** |
| Account number changed on the same record | Account **not updated** |
| Record removed from SDAT, MA or both | Nothing happens |

An update script therefore needs your decision on:

1. Which source wins for each field (owner, parcel, year built, address, type, unit)?
2. Address change: correct the existing Building, or end-date it and add a new one?
3. Owner change: end-date the old owner contact and add the new one, or overwrite?
4. Removed records: set INACTIVE/RETIRED, set DeletedInd = 1, or only report? Removed
   from one source or from both?
5. Account number change: same property with a new account, or a new property? Splits
   and merges?
6. Are the incoming tables always the full file, or only changes? How often?
7. May the script overwrite values staff changed by hand in UPR?
8. Apply automatically, or first list the changes for approval?

## 7. Please confirm

- Property type of flagged Properties is UNKNWN (SDAT has no land use). Correct?
- SDAT rows without CondoUnit on MA accounts of another land use stay unflagged. Correct?
- An SDAT account with some rows with and some without CondoUnit gets a Condo and a
  flagged Property. Correct?

## Verification

SQL Server 2022 CU27, 11/17 layout plus CondoUnitNullFlag, synthetic data:

- The CondoUnit rule, statistics, later CondoUnit and MA changes, upgrade of an R15
  database, and the corrections in section 5: all checks pass.
- On the standard test data the results equal R10, except that accounts without a
  CondoUnit are now flagged Properties and blank Condo Units are gone.
- 100,000 MA and 110,000 SDAT rows: first load 26 minutes on our slow test server (R15: 28;
  one run each). Rerun 4 minutes, no changes written; before the fix it did not finish.
  2,006 flagged Properties, 10,002 Condos, all with unit numbers.

Not yet run on your database.
