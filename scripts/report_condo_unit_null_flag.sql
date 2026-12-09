/*
================================================================================
  CondoUnitNullFlag report - 2026-12-03 (R17)
  Read-only. Statistics of Properties flagged CondoUnitNullFlag = 1 (SDAT records
  without a CondoUnit whose account is not in MA), and a check that every Condo
  loaded from SDAT alone has unit numbers. MA Condos follow MA's LUCategory and
  Unit column; their blank unit numbers are listed for information.

  Select the UPR database in SSMS, then run the whole file.
  Section 4 also reads dbo.SDATIncomingTableX1 (current incoming rows).
================================================================================
*/
SET NOCOUNT ON;
DECLARE @MaxDetailRows INT = 1000;   -- rows in the detail list (section 6)

IF COL_LENGTH(N'dbo.PROPERTY', N'CondoUnitNullFlag') IS NULL
    THROW 50001, 'dbo.PROPERTY.CondoUnitNullFlag is missing. Add the column and run the R17 loader first.', 1;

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
WHERE p.CondoUnitNullFlag = 1;
CREATE UNIQUE CLUSTERED INDEX IX_Flagged ON #Flagged (UPRID);

/* 1. Totals */
SELECT N'1. Totals' AS Section,
    Properties = COUNT(*),
    Flagged = SUM(CASE WHEN CondoUnitNullFlag = 1 THEN 1 ELSE 0 END),
    NotFlagged = SUM(CASE WHEN CondoUnitNullFlag = 0 THEN 1 ELSE 0 END),
    FlagIsNull = SUM(CASE WHEN CondoUnitNullFlag IS NULL THEN 1 ELSE 0 END),
    FlaggedPercent = CONVERT(DECIMAL(6,2), 100.0 * SUM(CASE WHEN CondoUnitNullFlag = 1 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0))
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

/* 5. Condo check. SDAT-only Condos: every one has a numbered Unit and no blank
      Unit (expected 0 / 0). MA Condos (an MA record is linked below them) follow
      MA's LUCategory and Unit column: blank unit numbers there are information. */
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
    CASE WHEN FromMA = 1 THEN N'MA Condo (information)' ELSE N'SDAT-only Condo (expected 0 / 0)' END AS CondoKind,
    Condos = COUNT(*),
    NumberedCondoUnits = ISNULL(SUM(NumberedUnits), 0),
    CondosWithoutNumberedUnit = ISNULL(SUM(CASE WHEN NumberedUnits = 0 THEN 1 ELSE 0 END), 0),
    CondoUnitsWithoutNumber = ISNULL(SUM(BlankUnits), 0)
FROM #Condo GROUP BY FromMA ORDER BY FromMA;
SELECT N'5. Condo check - records' AS Section,
    CASE WHEN FromMA = 1 THEN N'MA Condo, unit number blank in MA/SDAT' ELSE N'SDAT-only Condo without unit number' END AS Issue,
    UPRID, AccountNumber, NumberedUnits, BlankUnits
FROM #Condo WHERE NumberedUnits = 0 OR BlankUnits > 0 ORDER BY FromMA, UPRID;

/* 6. Detail */
SELECT TOP (@MaxDetailRows) N'6. Flagged Properties' AS Section, UPRID, PropertyID, AccountNumber,
    NormalizedAddress, OwnerName, Parcel, StatusCode
FROM #Flagged ORDER BY AccountNumber, UPRID;
GO
