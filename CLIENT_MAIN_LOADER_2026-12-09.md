> **Superseded by R19 (December 10, 2026, [CLIENT_MAIN_LOADER_2026-12-10.md](CLIENT_MAIN_LOADER_2026-12-10.md))**,
> which applies your 12/10 answers. The column name below still applies; use the R19 files.

# December 9 R18 — CondoUnitNullFlag renamed CondoUnitInd

Send **UPR_Main_Loader_2026-12-09_R18.zip**. R18 replaces R17. The only change is the
column name from your 12/9 layout. The loading rules are the same as R17
([CLIENT_MAIN_LOADER_2026-12-03.md](CLIENT_MAIN_LOADER_2026-12-03.md)).

1. `load_upr_master_2026-12-09_R18.sql`: main loader (column name).
2. `report_condo_unit_ind_2026-12-09.sql`: the statistics report, renamed from
   `report_condo_unit_null_flag` (column name).
3. `upr_layout_2026-12-09.sql`: layout with `PROPERTY.CondoUnitInd BIT NULL`, as in your
   12/9 PROPERTY table.
4. `check_upr_client_schema_2026-12-09.sql`: schema check (column name).
5. `list_upr_hierarchy_2026-12-09.sql`, `search_upr_by_address_2026-12-09.sql`,
   `demo_upr_property360_2026-12-09.sql`: the same as in R17, renamed only.

## 1. The column

`PROPERTY.CondoUnitInd` is the former `CondoUnitNullFlag`: same type (BIT NULL), same
position, same values.

| Value | Meaning |
|---|---|
| 1 | SDAT record without CondoUnit and without a similar MA record; loaded as Property → Building |
| 0 | Any other Property the loader wrote |
| NULL | Property loaded before R16 and not written since |

In the loader results and the report, "flagged" still means `CondoUnitInd = 1`.

## 2. Running it

- **Fresh schema:** run `upr_layout_2026-12-09.sql` (edit `USE`; it drops and recreates
  the UPR tables), then the loader (edit `USE`). Messages must show
  `UPR MAIN LOADER 2026-12-09 R18` and `Record layout check passed.`
- **Database already loaded with R16 or R17:** rename the column first. The values are
  kept:

  ```sql
  EXEC sp_rename N'dbo.PROPERTY.CondoUnitNullFlag', N'CondoUnitInd', N'COLUMN';
  ```

  SQL Server then prints "Caution: Changing any part of an object name could break
  scripts and stored procedures." That is expected. Your own views, procedures or queries
  that use the old name need the new name too.
  - On an R17-loaded database, R18 then changes nothing (`Row audit entries written: 0`).
  - On an R16-loaded database, R18 makes the R17 corrections (R17 guide, section 3).
  - If you run R18 or the report before the rename, they stop at the start, show this
    command, and change nothing.
- **Database loaded with R15 or earlier:**
  `ALTER TABLE dbo.PROPERTY ADD CondoUnitInd BIT NULL;`

## 3. Still open

Section 5 of the R17 guide: an SDAT row at the address of an MA record of a different
account that is not a C Number; MA Condo rows with a blank Unit value; flagged property
type UNKNWN; an SDAT-only account with rows with and without CondoUnit; the update-script
decisions (R16 guide, section 6).

## Verification

SQL Server 2022 CU27, your 12/9 layout, synthetic data:

- All R17 checks pass with the new column name. Every MA record is placed exactly as R15
  placed it, and reruns write nothing.
- Database loaded with R17 on the old name, then the rename, then R18: every value kept,
  nothing written, same result as a fresh R18 load.
- Database loaded with R16 on the old name: R18 and the report stop with the rename
  command and change nothing. After the rename, the same result as a fresh load.
- The 100,000 MA / 110,000 SDAT timing was not repeated: only names changed. The R17
  figures apply (first load 26 minutes, rerun 4.5 minutes).

Not yet run on your database.
