/*
================================================================================
  CondoUnitInd report - 2026-12-10 (R19; the column was CondoUnitNullFlag in R16/R17)
  Read-only. Statistics of Properties flagged CondoUnitInd = 1 (SDAT records
  without a CondoUnit and without a similar MA record), and a check that every
  Condo has unit numbers only (R19: a Condo record without a unit number is a
  Property, from MA and SDAT alike).

  Select the UPR database in SSMS, then run the whole file.
  Section 4 also reads dbo.SDATIncomingTableX1 (current incoming rows).
================================================================================
*/
SET NOCOUNT ON;
/* Column check in its own batch: a missing column would otherwise stop the batch
   below at compile time with only "Invalid column name". */
IF COL_LENGTH(N'dbo.PROPERTY', N'CondoUnitInd') IS NULL
BEGIN
    IF COL_LENGTH(N'dbo.PROPERTY', N'CondoUnitNullFlag') IS NOT NULL
        RAISERROR('dbo.PROPERTY.CondoUnitNullFlag was renamed CondoUnitInd (12/9 layout). Run: EXEC sp_rename N''dbo.PROPERTY.CondoUnitNullFlag'', N''CondoUnitInd'', N''COLUMN''; then run this report again.', 16, 1);
    ELSE
        RAISERROR('dbo.PROPERTY.CondoUnitInd is missing. Add the column and run the R19 loader first.', 16, 1);
    SET NOEXEC ON;   -- the rest is only compiled, not run
END
GO
DECLARE @MaxDetailRows INT = 1000;   -- rows in the detail list (section 6)

DROP TABLE IF EXISTS #Flagged;
SELECT p.UPRID, p.PropertyID, u.AccountNumber, p.OwnerName, p.Parcel, p.StatusCode,
    a.AddressID, a.NormalizedAddress, a.City, ZIP5 = LEFT(a.ZipCode, 5)
INTO #Flagged
FROM dbo.PROPERTY p
INNER JOIN dbo.UPR u ON u.UPRID = p.UPRID
OUTER APPLY (
    SELECT TOP (1) ad.AddressID, ad.NormalizedAddress, ad.City, ad.ZipCode
    FROM dbo.UPR_ADDRESS ua INNER JOIN dbo.ADDRESS ad ON ad.AddressID = ua.AddressID
    WHERE ua.UPRID = p.UPRID ORDER BY ua.PrimaryInd DESC, ua.UPRAddressID
) a
WHERE p.CondoUnitInd = 1;
CREATE UNIQUE CLUSTERED INDEX IX_Flagged ON #Flagged (UPRID);

/* 1. Totals */
SELECT N'1. Totals' AS Section,
    Properties = COUNT(*),
    Flagged = SUM(CASE WHEN CondoUnitInd = 1 THEN 1 ELSE 0 END),
    NotFlagged = SUM(CASE WHEN CondoUnitInd = 0 THEN 1 ELSE 0 END),
    FlagIsNull = SUM(CASE WHEN CondoUnitInd IS NULL THEN 1 ELSE 0 END),
    FlaggedPercent = CONVERT(DECIMAL(6,2), 100.0 * SUM(CASE WHEN CondoUnitInd = 1 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0))
FROM dbo.PROPERTY;

/* 2. By ZIP and city */
SELECT N'2. By ZIP / City' AS Section, ZIP5, City, COUNT(*) AS Flagged
FROM #Flagged GROUP BY ZIP5, City ORDER BY Flagged DESC, ZIP5, City;

/* 3. Data present on the flagged Properties */
SELECT N'3. Data present' AS Section,
    Flagged = COUNT(*),
    WithOwner = SUM(CASE WHEN NULLIF(LTRIM(RTRIM(OwnerName)), '') IS NOT NULL THEN 1 ELSE 0 END),
    WithParcel = SUM(CASE WHEN NULLIF(LTRIM(RTRIM(Parcel)), '') IS NOT NULL THEN 1 ELSE 0 END),
    WithAddress = SUM(CASE WHEN AddressID IS NOT NULL THEN 1 ELSE 0 END),
    SameAddressAsAnotherRoot = SUM(shared.IsShared)
FROM #Flagged f
CROSS APPLY (SELECT IsShared = CASE WHEN EXISTS (
    SELECT 1 FROM dbo.UPR_ADDRESS o INNER JOIN dbo.UPR r ON r.UPRID = o.UPRID AND r.ParentUPRID IS NULL
    WHERE o.AddressID = f.AddressID AND o.UPRID <> f.UPRID) THEN 1 ELSE 0 END) shared;

/* 4. By SDAT DwellingUnits of the current incoming row */
IF OBJECT_ID(N'dbo.SDATIncomingTableX1', N'U') IS NOT NULL
    EXEC sys.sp_executesql N'
    SELECT N''4. By SDAT DwellingUnits'' AS Section,
        DwellingUnits = CASE WHEN s.RealPropertyTaxInformationID IS NULL THEN N''(no current SDAT row)''
            WHEN TRY_CONVERT(INT, s.DwellingUnits) IS NULL THEN N''(none)'' WHEN TRY_CONVERT(INT, s.DwellingUnits) <= 0 THEN N''0''
            WHEN TRY_CONVERT(INT, s.DwellingUnits) = 1 THEN N''1'' ELSE N''2 or more'' END,
        COUNT(*) AS SDATRows
    FROM #Flagged f
    INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = f.UPRID AND x.SourceSystem = N''KDAT'' AND x.IdentifierType = N''SOURCE_RECORD_ID''
    LEFT JOIN dbo.SDATIncomingTableX1 s ON CONVERT(VARCHAR(150), s.RealPropertyTaxInformationID) = x.IdentifierValue
    GROUP BY CASE WHEN s.RealPropertyTaxInformationID IS NULL THEN N''(no current SDAT row)''
            WHEN TRY_CONVERT(INT, s.DwellingUnits) IS NULL THEN N''(none)'' WHEN TRY_CONVERT(INT, s.DwellingUnits) <= 0 THEN N''0''
            WHEN TRY_CONVERT(INT, s.DwellingUnits) = 1 THEN N''1'' ELSE N''2 or more'' END
    ORDER BY SDATRows DESC;';

/* 5. Condo check. Every Condo has a numbered Unit and no blank Unit (expected 0 / 0),
      shown apart for MA Condos (an MA record is linked below them) and SDAT-only
      Condos. A blank Unit left by an earlier load is listed (it is sent to review). */
DROP TABLE IF EXISTS #Condo;
SELECT c.UPRID, u.AccountNumber,
    NumberedUnits = SUM(CASE WHEN un.UnitNumber IS NOT NULL THEN 1 ELSE 0 END),
    BlankUnits = SUM(CASE WHEN un.UnitID IS NOT NULL AND un.UnitNumber IS NULL THEN 1 ELSE 0 END),
    FromMA = CONVERT(BIT, 0)
INTO #Condo
FROM dbo.CONDO c
INNER JOIN dbo.UPR u ON u.UPRID = c.UPRID
LEFT JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = c.UPRID
LEFT JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID
GROUP BY c.UPRID, u.AccountNumber;
UPDATE k SET FromMA = 1
FROM #Condo k
WHERE EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE cl
              INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = cl.DescendantUPRID
              WHERE cl.AncestorUPRID = k.UPRID AND x.SourceSystem = N'ADDRESS_MASTER');
SELECT N'5. Condo check' AS Section,
    CASE WHEN FromMA = 1 THEN N'MA Condo (expected 0 / 0)' ELSE N'SDAT-only Condo (expected 0 / 0)' END AS CondoKind,
    Condos = COUNT(*),
    NumberedCondoUnits = ISNULL(SUM(NumberedUnits), 0),
    CondosWithoutNumberedUnit = ISNULL(SUM(CASE WHEN NumberedUnits = 0 THEN 1 ELSE 0 END), 0),
    CondoUnitsWithoutNumber = ISNULL(SUM(BlankUnits), 0)
FROM #Condo GROUP BY FromMA ORDER BY FromMA;
SELECT N'5. Condo check - records' AS Section,
    CASE WHEN FromMA = 1 THEN N'MA Condo with a blank Unit (earlier load; see review)' ELSE N'SDAT-only Condo without unit number' END AS Issue,
    UPRID, AccountNumber, NumberedUnits, BlankUnits
FROM #Condo WHERE NumberedUnits = 0 OR BlankUnits > 0 ORDER BY FromMA, UPRID;

/* 6. Detail */
SELECT TOP (@MaxDetailRows) N'6. Flagged Properties' AS Section, UPRID, PropertyID, AccountNumber,
    NormalizedAddress, OwnerName, Parcel, StatusCode
FROM #Flagged ORDER BY AccountNumber, UPRID;
GO
SET NOEXEC OFF;
GO
