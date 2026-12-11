/* RELEASE: UPR MAIN LOADER 2026-12-10 R19
================================================================================
  UPR Master Load Script - Hierarchical model (v2)

  Source of truth: docs/NewUPRTABLEUSED.docx + docs/Response.docx
  Schema:          ddl/03_new_upr_schema.sql

  Replaces the flat UPROPERTYRECORDS load completely.
  Legacy flat loader archived as: legacy/load_upr_master_legacy_flat.sql

  CLIENT RULES (Response.docx):
    1) NewUPRTABLEUSED is source of truth; replace old model completely
    2) COMPLEX when MA MultiFamily + Account# + 2+ distinct building addresses.
       Every incoming row for that account - including SDAT / condo-typed rows -
       stays inside the one Complex. The account never also becomes a Condo.
    3) MultiFamily with 1 address -> Property -> Building -> Unit
    4) SDAT-only account: Condo -> Building -> Unit; account on Condo UPR.
       Shared accounts follow MA's Complex or uniquely matched MA group;
       unmatched/ambiguous shared SDAT rows go to Review_Q, never default Condo.
    5) SF / Warehouse / Office / Park / etc -> Property -> Building only, no Unit
       (not a dwelling-unit record type)
    6) Address via ADDRESS + UPR_ADDRESS only; Contact required when address valid
    7) Staging in temp tables after validate/normalize; print statistics
    8) AccountNumber required on every incoming record; no account -> reject to
       Review_Q (INSUFFICIENT_DATA), never written to UPR. Not unique on UPR
       (one account can span several UPR rows). CommunityName on COMPLEX only.
    9) MULTI/APT/CONDO rows resolve to Units. Real source Unit numbers are
       retained. An unambiguous blank MA/SDAT pair shares one Unit; other blank
       rows retain independent Units (MA N/A, SDAT NULL on new inserts).
       Never invent MA-<id>/SD-<id> unit labels.
   10) Missing/placeholder Parcel numbers stay NULL and do not cause Review_Q.

  Prerequisites: existing UPR/source schema and the client's nine-column AuditLog
  with REF_ENTITY_IDENTIFICATION. No audit-extension installation is required.
  Loader INSERT/UPDATE/DELETE changes are captured and written to AuditLog with
  readable text values. No audit support tables or trigger installer is required.
  Existing audit-writing triggers require review to avoid duplicate/JSON events.
  Historical audit rows are preserved; row auditing covers loader statements.
  Re-runnable: unchanged incoming data inserts no business rows (batch audit remains).

  October 2 closure correction is included in this MAIN script:
    - Level counts parent links within each ancestor/descendant pair (self = 0).
    - Ensures composite uniqueness and indexes for both traversal directions.
    - Reuses equivalent existing indexes, including the composite primary key.
    - Existing duplicate pairs stop the load with a diagnostic; no silent deletion.
  Run test/check_upr_closure_distance.sql after the load. No separate Level repair
  or manual edits to Step 12 are needed with this version.
  October 2 R2: supports the client schema without UPR_CONDO_LEGACY,
  AUDIT_LOG_CONTEXT, UPR_LOAD_RUN or the AUDIT_LOG compatibility view.

  October 5 R3: detects NewValue (client) or NewValues (prior project layout),
  preserves existing VARCHAR/NVARCHAR types, and never renames the audit column.

  October 5 R4: seeds required standard dictionary metadata; supports identity,
  default-generated and serialized manual INT entity IDs without renumbering.

  October 5 R5: preserves existing Level type/nullability and dependent indexes;
  no ALTER COLUMN or new closure CHECK constraint during loading.

  October 6 R6: supplies nullable manual audit IDs and validates the mapping
  before business loading and immediately before the audit INSERT.
  October 6 R7: checks audit INSERT metadata before business loading and verifies
  that the summary row was persisted before commit.

  October 6 R8: loader-owned row audit, readable before/after values, explicit UPR
  write statistics, and batched audit INSERTs. Existing history is not rewritten.

  October 8 R9: Condo Units now use their linked Building as ParentUPRID.
  Existing direct Condo -> Unit links are repaired only when UNIT.BuildingID
  identifies a Building under that same root Condo. IDs are preserved, repair
  is audited, and Step 12 recalculates pair distances. Inconsistent links stop
  with a diagnostic; no building is guessed from an address or example ID.

  EDIT USE database name to match your environment.
================================================================================
  October 14 R10: reuse compatible closure indexes regardless of name. If the
  preferred name is occupied, create the required index using an unused suffixed
  name; preserve existing definitions. Index setup runs in Step 0, after duplicate
  pair validation and before business loading. R9 hierarchy/audit rules unchanged.

  November 2 R11: C Number Complex / Building / Unit rule (client request).
    - C Number = MA Account in C-number format (for example C000062). A C Number
      with an MA MultiFamily/Apartment row is a candidate Complex (rule 2/3 still
      decide Complex vs single-address Property).
    - Candidate Buildings = distinct normalized MA street addresses within that
      C Number. City/ZIP spelling variants of one street address are one Building.
    - A candidate Building is VALIDATED only when its MA rows carry one ZIP, no
      other MA account uses the same street address, and no existing root blocks
      the Complex. Unvalidated candidates keep the R10 behaviour and are reported.
    - SDAT condo rows (CondoUnit present, account not in MA) that match exactly one
      VALIDATED Building by normalized street address (+ compatible ZIP) become
      Units of that Building. The Unit keeps its own SDAT account and owner; the
      parent never takes a unit's owner, account or parcel. Rows already loaded
      elsewhere are not moved automatically.
    - Street numbers: tab/CR/LF/non-breaking spaces are removed before leading
      zeros are stripped (02310 -> 2310) on both MA and SDAT.
    - Results: C Number building validation and SDAT match grids (set
      @ShowCNumberReview = 0 to hide them).

  November 3 R12: client record layout metadata names.
    - UPR / BUILDING / UNIT: UpdateDate (was UpdatedDate).
    - UPR_ADDRESS: PrimaryInd (was IsPrimary).
    - REF_PROPERTYTYPE: LastUpdateUserID / LastUpdateDate (were LastUpdatedUserID /
      LastUpdatedDate); CreationUserID, CreationDate, DeletedInd unchanged.
    - Audit entity dictionary seed fills ActiveInd/IsActive, CreationDate/
      CreatedDate, CreationUserID/CreatedBy, DeletedInd, LastUpdateUserID and
      LastUpdateDate when required, so either naming works there.
    - New record layout check runs first: it lists every missing loader column and
      every required column the loader does not fill, then stops the whole script
      before anything is changed. R11 rules are unchanged.

  November 6 R13: client data structure changes (DataStructureChanges_Layout_11_6_2026).
    - Every insert fills the record metadata the layout requires: CreationDate,
      CreationUserID, LastUpdateUserID, LastUpdateDate and DeletedInd/DeleteInd
      (names exactly as in the layout). Every update sets LastUpdateUserID and
      LastUpdateDate. UPR/COMPLEX CreatedBy and UpdatedBy are no longer used.
    - UNIT.BuildingID removed: a Unit's Building is its UPR.ParentUPRID. Unit reuse,
      address links and repairs use that link. Units attached directly to a Condo
      are reported and stop the load (no Building can be identified for them).
    - No assumed unit numbers: blank units are NULL (no N/A); earlier N/A values
      are cleared to NULL.
    - AuditLog / UPRSTATUSHISTORY: ChangeDate (was ChangedDate).
    - Closure: an index leading with DescendantUPRID that contains AncestorUPRID
      (the layout's IX_UPR_CLOSURE_Descendant) is reused; no extra index.

  November 11 R14: client renamed DeletedInd to DeleteInd in the record layout.
    - COMPLEX, PROPERTY, CONDO, BUILDING and REF_PROPERTYTYPE inserts now write
      DeleteInd (ADDRESS, UNIT and CONTACT already did). The audit entity
      dictionary accepts DeleteInd or DeletedInd. No rule changes.

  November 19 R15: record layout of 11/17/2026 and records wrongly sent to Review.
    - Layout: DeletedInd on every table again (REF_CONTACTTYPE keeps DeleteInd, as
      in the layout). UPR gets DeletedInd; UPR_ADDRESS, UPR_CONTACT and the REF
      seeds get CreationUserID/CreationDate/LastUpdateUserID/LastUpdateDate; CONTACT
      gets CreationUserID; link-table updates set LastUpdate*. AuditLog and
      UPRSTATUSHISTORY: UpdatedBy / LastUpdated (were ChangedBy / ChangeDate);
      AuditLog rows also carry the record metadata.
    - SDAT rows whose account is in MA are no longer sent to Review only because
      the SDAT premises address is spelled differently or differs: see
      SDAT_MA_MATCH (STREET_SPELLING, ACCOUNT_ONLY, OWN_PROPERTY). Only rows that
      match more than one MA parent of the account still go to Review.
    - Source text 'NULL' (an exported NULL) is no value, e.g. CondoUnit 'NULL' no
      longer becomes unit number 'NULL'.
    - MA StreetSuffix is part of the street number (822-H ROCKVILLE PIKE), so
      lettered shop addresses are distinct addresses.
    - Results: SDAT match-method counts and, with @ShowReviewDetail = 1, every
      Review row with its source record ID and exact reason.

  December 1 R16: SDAT CondoUnit rule (client) and corrections to R15.
    - SDAT condo records with no CondoUnit are Properties with
      PROPERTY.CondoUnitInd = 1 (Property -> Building). Others get 0.
    - A Condo always has unit numbers: no blank Condo Units; an MA Condo account
      without any unit number is a Property.
    - Rerun: Condo <-> flagged Property is converted in place when safe, otherwise
      sent to review (CONDO_UNIT_RECLASSIFY). The flag follows later SDAT/MA files.
    - Results: CondoUnit statistics, flagged breakdown and Condo check.
    - Source records already loaded under another parent type go to review; every
      rerun used to add one more duplicate Property root (also before R15).
    - R15 corrections: StreetSuffix no longer applies to MultiFamily / Apartment /
      Condo rows (it broke C Number unit matching and one-address MultiFamily
      Properties); SDAT rows whose account has several MA addresses at the same
      base number load as their own Property instead of going to review.

  December 3 R17: the CondoUnit rule applies to SDAT records only (client).
    - MA records keep the parent their MA LUCategory gives them, C Number groups
      included. R16's MA changes are withdrawn: an MA Condo account without any
      unit number is a Condo again (not a Property), and an MA or SDAT row without
      a unit number under an MA Condo gets its Unit again (UnitNumber NULL), as
      in R15 and earlier.
    - CondoUnitInd = 1 only for SDAT rows without a CondoUnit whose account
      is not in MA. SDAT rows on MA accounts follow MA and are never flagged.
    - Condo check: SDAT-only Condos (expected 0 problems) are counted apart from
      MA Condos whose MA/SDAT unit number is blank (information).
    - An SDAT row that has a similar MA record follows that record's C Number
      grouping or LUCategory (client, December 3). Same account: as above. At the
      street address of a validated C Number Building (account not in MA): a Unit
      of that Building, as R11 did for rows with a CondoUnit; without a CondoUnit
      the Unit has no unit number and the row is not flagged (R16 made it a flagged
      Property). It never shares a blank Unit with an MA row. A row already loaded
      elsewhere is not moved (LOADED_ELSEWHERE, as in R11).

  December 9 R18: client layout change only. PROPERTY.CondoUnitNullFlag is renamed
    CondoUnitInd (same BIT NULL column, same values: 1 = SDAT record without a
    CondoUnit, loaded as a Property). The notes above use the new name. A database
    loaded with R16/R17 renames the column first (sp_rename, values kept); the
    layout check names the command when it finds the old column.

  December 10 R19: client answers to the R17 questions.
    - A Condo record without a unit number is a Property (client: "MA Condo rows
      with a blank Unit value ... should be treated as property"; "All SDAT with
      CondoUnit value go as Condo else property"). Per row: an MA row with
      LUCategory Condo and a blank Unit, and an SDAT row that follows an MA Condo
      without a CondoUnit, load as Property -> Building, type CONDO, one Property
      per account and street address, no Unit. Rows with a unit number stay Units
      of the Condo, so an account can have a Condo and a Property. MA records are
      not flagged (CondoUnitInd = 0). C Number groups are unchanged.
    - An SDAT row without CondoUnit whose account is not in MA, at a street address
      MA has under another account (not a C Number Building), takes that MA
      record's type (LUCategory) and is not flagged; it keeps its own record and is
      not joined to the MA record (client: "follow the LUCategory only and
      determine entity. Unless there is CNUMBER"). MA types that differ at the
      address: flagged Property, type UNKNWN, counted.
    - Loaded earlier: a Condo whose rows all lack unit numbers becomes a Property
      in place (same UPRID); blank Units under a Condo that also has numbered Units
      go to review (they need a Property root of their own).
*/
USE UPRXDB_TEST;
GO
PRINT N'UPR MAIN LOADER 2026-12-10 R19';
GO

/* Required for filtered indexes. SSMS sets these ON, sqlcmd does not:
   without them CREATE INDEX and later INSERTs fail with error 1934. */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
/* Use a dedicated connection without a caller-owned transaction.
   Never roll back a caller's work. Failure details remain in Messages. */
IF @@TRANCOUNT <> 0
BEGIN
    /* RAISERROR leaves a caller transaction intact even with XACT_ABORT ON. */
    RAISERROR ('Run the loader outside an existing transaction.', 16, 1);
    RETURN;
END;
GO

/* RECORD_LAYOUT_PREFLIGHT_BEGIN
   November 2026 record layout check, before any object or row is changed.
   The main load batch names these columns directly; a renamed column would
   otherwise stop it at compile time with only "Invalid column name". */
SET NOCOUNT ON;
DECLARE @LoaderColumns TABLE(TableName SYSNAME,ColumnName SYSNAME,PRIMARY KEY(TableName,ColumnName));
INSERT @LoaderColumns(TableName,ColumnName) VALUES
    (N'ADDRESS',N'AddressID'),
    (N'ADDRESS',N'City'),
    (N'ADDRESS',N'CreationDate'),
    (N'ADDRESS',N'CreationUserID'),
    (N'ADDRESS',N'DeletedInd'),
    (N'ADDRESS',N'LastUpdateDate'),
    (N'ADDRESS',N'LastUpdateUserID'),
    (N'ADDRESS',N'NormalizedAddress'),
    (N'ADDRESS',N'State'),
    (N'ADDRESS',N'StreetDirection'),
    (N'ADDRESS',N'StreetName'),
    (N'ADDRESS',N'StreetNumber'),
    (N'ADDRESS',N'StreetSuffix'),
    (N'ADDRESS',N'StreetType'),
    (N'ADDRESS',N'XCoordinate'),
    (N'ADDRESS',N'YCoordinate'),
    (N'ADDRESS',N'ZipCode'),
    (N'AuditLog',N'AuditID'),
    (N'AuditLog',N'CreationDate'),
    (N'AuditLog',N'CreationUserID'),
    (N'AuditLog',N'EntityNameID'),
    (N'AuditLog',N'EntityRecordID'),
    (N'AuditLog',N'LastUpdateDate'),
    (N'AuditLog',N'LastUpdateUserID'),
    (N'AuditLog',N'LastUpdated'),
    (N'AuditLog',N'OldValues'),
    (N'AuditLog',N'OperationType'),
    (N'AuditLog',N'UPRID'),
    (N'AuditLog',N'UpdatedBy'),
    (N'BUILDING',N'BuildingID'),
    (N'BUILDING',N'BuildingName'),
    (N'BUILDING',N'CreationDate'),
    (N'BUILDING',N'CreationUserID'),
    (N'BUILDING',N'DeletedInd'),
    (N'BUILDING',N'LastUpdateDate'),
    (N'BUILDING',N'LastUpdateUserID'),
    (N'BUILDING',N'StatusCode'),
    (N'BUILDING',N'UPRID'),
    (N'BUILDING',N'YearBuilt'),
    (N'COMPLEX',N'CommunityName'),
    (N'COMPLEX',N'ComplexID'),
    (N'COMPLEX',N'CreationDate'),
    (N'COMPLEX',N'CreationUserID'),
    (N'COMPLEX',N'DeletedInd'),
    (N'COMPLEX',N'LastUpdateDate'),
    (N'COMPLEX',N'LastUpdateUserID'),
    (N'COMPLEX',N'PropertyTypeID'),
    (N'COMPLEX',N'StatusCode'),
    (N'COMPLEX',N'UPRID'),
    (N'CONDO',N'CondoID'),
    (N'CONDO',N'CreationDate'),
    (N'CONDO',N'CreationUserID'),
    (N'CONDO',N'DeletedInd'),
    (N'CONDO',N'LastUpdateDate'),
    (N'CONDO',N'LastUpdateUserID'),
    (N'CONDO',N'OwnerName'),
    (N'CONDO',N'StatusCode'),
    (N'CONDO',N'UPRID'),
    (N'CONTACT',N'AddressLine1'),
    (N'CONTACT',N'AddressLine2'),
    (N'CONTACT',N'City'),
    (N'CONTACT',N'ContactID'),
    (N'CONTACT',N'ContactTypeID'),
    (N'CONTACT',N'CreationDate'),
    (N'CONTACT',N'CreationUserID'),
    (N'CONTACT',N'DeletedInd'),
    (N'CONTACT',N'Email'),
    (N'CONTACT',N'FirstName'),
    (N'CONTACT',N'LastName'),
    (N'CONTACT',N'LastUpdateDate'),
    (N'CONTACT',N'LastUpdateUserID'),
    (N'CONTACT',N'MiddleName'),
    (N'CONTACT',N'OrganizationName'),
    (N'CONTACT',N'Phone'),
    (N'CONTACT',N'State'),
    (N'CONTACT',N'StatusCode'),
    (N'CONTACT',N'ZipCode'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'CreationDate'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'ExternalIdentifierID'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'IdentifierType'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'IdentifierValue'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'SourceSystem'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'UPRID'),
    (N'MAIncomingTableX1',N'Account'),
    (N'MAIncomingTableX1',N'City'),
    (N'MAIncomingTableX1',N'LUCategory'),
    (N'MAIncomingTableX1',N'MasterAddressID'),
    (N'MAIncomingTableX1',N'ParcelNumber'),
    (N'MAIncomingTableX1',N'StreetName'),
    (N'MAIncomingTableX1',N'StreetNumber'),
    (N'MAIncomingTableX1',N'StreetType'),
    (N'MAIncomingTableX1',N'Unit'),
    (N'MAIncomingTableX1',N'XCoordinate'),
    (N'MAIncomingTableX1',N'YCoordinate'),
    (N'MAIncomingTableX1',N'ZipCode'),
    (N'PROPERTY',N'CondoUnitInd'),
    (N'PROPERTY',N'CreationDate'),
    (N'PROPERTY',N'CreationUserID'),
    (N'PROPERTY',N'DeletedInd'),
    (N'PROPERTY',N'LastUpdateDate'),
    (N'PROPERTY',N'LastUpdateUserID'),
    (N'PROPERTY',N'OwnerName'),
    (N'PROPERTY',N'Parcel'),
    (N'PROPERTY',N'PropertyID'),
    (N'PROPERTY',N'PropertyName'),
    (N'PROPERTY',N'PropertyTypeID'),
    (N'PROPERTY',N'StatusCode'),
    (N'PROPERTY',N'UPRID'),
    (N'REF_ADDRESSROLE',N'ActiveInd'),
    (N'REF_ADDRESSROLE',N'AddressRoleCode'),
    (N'REF_ADDRESSROLE',N'AddressRoleID'),
    (N'REF_ADDRESSROLE',N'CreationDate'),
    (N'REF_ADDRESSROLE',N'CreationUserID'),
    (N'REF_ADDRESSROLE',N'DeletedInd'),
    (N'REF_ADDRESSROLE',N'Description'),
    (N'REF_ADDRESSROLE',N'LastUpdateDate'),
    (N'REF_ADDRESSROLE',N'LastUpdateUserID'),
    (N'REF_CONTACTTYPE',N'ActiveInd'),
    (N'REF_CONTACTTYPE',N'ContactTypeCode'),
    (N'REF_CONTACTTYPE',N'ContactTypeID'),
    (N'REF_CONTACTTYPE',N'CreationDate'),
    (N'REF_CONTACTTYPE',N'CreationUserID'),
    (N'REF_CONTACTTYPE',N'DeleteInd'),
    (N'REF_CONTACTTYPE',N'Description'),
    (N'REF_CONTACTTYPE',N'LastUpdateDate'),
    (N'REF_CONTACTTYPE',N'LastUpdateUserID'),
    (N'REF_ENTITYTYPE',N'ActiveInd'),
    (N'REF_ENTITYTYPE',N'CreationDate'),
    (N'REF_ENTITYTYPE',N'CreationUserID'),
    (N'REF_ENTITYTYPE',N'DeletedInd'),
    (N'REF_ENTITYTYPE',N'Description'),
    (N'REF_ENTITYTYPE',N'EntityTypeID'),
    (N'REF_ENTITYTYPE',N'LastUpdateDate'),
    (N'REF_ENTITYTYPE',N'LastUpdateUserID'),
    (N'REF_ENTITY_IDENTIFICATION',N'EntityID'),
    (N'REF_ENTITY_IDENTIFICATION',N'EntityName'),
    (N'REF_PROPERTYTYPE',N'AllowsBuildings'),
    (N'REF_PROPERTYTYPE',N'AllowsUnits'),
    (N'REF_PROPERTYTYPE',N'CreationDate'),
    (N'REF_PROPERTYTYPE',N'CreationUserID'),
    (N'REF_PROPERTYTYPE',N'DeletedInd'),
    (N'REF_PROPERTYTYPE',N'LastUpdateDate'),
    (N'REF_PROPERTYTYPE',N'LastUpdateUserID'),
    (N'REF_PROPERTYTYPE',N'PropertyTypeCode'),
    (N'REF_PROPERTYTYPE',N'PropertyTypeID'),
    (N'REF_PROPERTYTYPE',N'PropertyTypeName'),
    (N'REF_ROLETYPE',N'ActiveInd'),
    (N'REF_ROLETYPE',N'CreationDate'),
    (N'REF_ROLETYPE',N'CreationUserID'),
    (N'REF_ROLETYPE',N'DeletedInd'),
    (N'REF_ROLETYPE',N'Description'),
    (N'REF_ROLETYPE',N'LastUpdateDate'),
    (N'REF_ROLETYPE',N'LastUpdateUserID'),
    (N'REF_ROLETYPE',N'RoleTypeCode'),
    (N'REF_ROLETYPE',N'RoleTypeID'),
    (N'SDATIncomingTableX1',N'AccountNumber'),
    (N'SDATIncomingTableX1',N'DwellingUnits'),
    (N'SDATIncomingTableX1',N'Owner'),
    (N'SDATIncomingTableX1',N'Parcel'),
    (N'SDATIncomingTableX1',N'PremisesCity'),
    (N'SDATIncomingTableX1',N'PremisesNumber'),
    (N'SDATIncomingTableX1',N'PremisesState'),
    (N'SDATIncomingTableX1',N'PremisesStreetName'),
    (N'SDATIncomingTableX1',N'PremisesStreetType'),
    (N'SDATIncomingTableX1',N'PremisesZipCode'),
    (N'SDATIncomingTableX1',N'RealPropertyTaxInformationID'),
    (N'SDATIncomingTableX1',N'YearBuilt'),
    (N'UNIT',N'BathroomCount'),
    (N'UNIT',N'BedroomCount'),
    (N'UNIT',N'CreationDate'),
    (N'UNIT',N'CreationUserID'),
    (N'UNIT',N'DeletedInd'),
    (N'UNIT',N'FloorNumber'),
    (N'UNIT',N'HasLegalIdentity'),
    (N'UNIT',N'LastUpdateDate'),
    (N'UNIT',N'LastUpdateUserID'),
    (N'UNIT',N'StatusCode'),
    (N'UNIT',N'UPRID'),
    (N'UNIT',N'UnitID'),
    (N'UNIT',N'UnitNumber'),
    (N'UNIT',N'UnitTypeCode'),
    (N'UPR',N'AccountNumber'),
    (N'UPR',N'CreationDate'),
    (N'UPR',N'CreationUserID'),
    (N'UPR',N'DeletedInd'),
    (N'UPR',N'EntityTypeID'),
    (N'UPR',N'LastUpdateDate'),
    (N'UPR',N'LastUpdateUserID'),
    (N'UPR',N'ParentUPRID'),
    (N'UPR',N'StatusCode'),
    (N'UPR',N'UPRID'),
    (N'UPRMATCHREVIEW_Q',N'Decision'),
    (N'UPRMATCHREVIEW_Q',N'IncomingSourceSystem'),
    (N'UPRMATCHREVIEW_Q',N'MA_Account'),
    (N'UPRMATCHREVIEW_Q',N'MA_NormalizedIncomingAddress'),
    (N'UPRMATCHREVIEW_Q',N'MA_ParcelID'),
    (N'UPRMATCHREVIEW_Q',N'ProcessingTimestamp'),
    (N'UPRMATCHREVIEW_Q',N'ReasonForNoMatch'),
    (N'UPRMATCHREVIEW_Q',N'ReviewStatus'),
    (N'UPRMATCHREVIEW_Q',N'Reviewer'),
    (N'UPRMATCHREVIEW_Q',N'SDAT_AccountNumber'),
    (N'UPRMATCHREVIEW_Q',N'SDAT_NormalizedIncomingAddress'),
    (N'UPRMATCHREVIEW_Q',N'SDAT_ParcelID'),
    (N'UPRMATCHREVIEW_Q',N'UPRID'),
    (N'UPRMATCHREVIEW_Q',N'UPRMatchReviewID'),
    (N'UPRSTATUSHISTORY',N'BuildingID'),
    (N'UPRSTATUSHISTORY',N'CNumber'),
    (N'UPRSTATUSHISTORY',N'ChangeReason'),
    (N'UPRSTATUSHISTORY',N'ChangeSource'),
    (N'UPRSTATUSHISTORY',N'City'),
    (N'UPRSTATUSHISTORY',N'Email'),
    (N'UPRSTATUSHISTORY',N'LastUpdated'),
    (N'UPRSTATUSHISTORY',N'LevelInd'),
    (N'UPRSTATUSHISTORY',N'MaillingAddress1'),
    (N'UPRSTATUSHISTORY',N'MaillingAddress2'),
    (N'UPRSTATUSHISTORY',N'NewStatusCode'),
    (N'UPRSTATUSHISTORY',N'Notes'),
    (N'UPRSTATUSHISTORY',N'OldStatusCode'),
    (N'UPRSTATUSHISTORY',N'Owner'),
    (N'UPRSTATUSHISTORY',N'OwnershipEndDate'),
    (N'UPRSTATUSHISTORY',N'OwnershipStartDate'),
    (N'UPRSTATUSHISTORY',N'ParcelID'),
    (N'UPRSTATUSHISTORY',N'Phone'),
    (N'UPRSTATUSHISTORY',N'PropertyName'),
    (N'UPRSTATUSHISTORY',N'PropertyTypeCode'),
    (N'UPRSTATUSHISTORY',N'SDATAccountNumber'),
    (N'UPRSTATUSHISTORY',N'State'),
    (N'UPRSTATUSHISTORY',N'StreetName'),
    (N'UPRSTATUSHISTORY',N'StreetNumber'),
    (N'UPRSTATUSHISTORY',N'StreetType'),
    (N'UPRSTATUSHISTORY',N'UPRID'),
    (N'UPRSTATUSHISTORY',N'UPRStatusHistoryID'),
    (N'UPRSTATUSHISTORY',N'UnitNumber'),
    (N'UPRSTATUSHISTORY',N'UnitType'),
    (N'UPRSTATUSHISTORY',N'UpdatedBy'),
    (N'UPRSTATUSHISTORY',N'ZipCode'),
    (N'UPR_ADDRESS',N'AddressID'),
    (N'UPR_ADDRESS',N'AddressRoleID'),
    (N'UPR_ADDRESS',N'CreationDate'),
    (N'UPR_ADDRESS',N'CreationUserID'),
    (N'UPR_ADDRESS',N'DeletedInd'),
    (N'UPR_ADDRESS',N'EffectiveDate'),
    (N'UPR_ADDRESS',N'EndDate'),
    (N'UPR_ADDRESS',N'LastUpdateDate'),
    (N'UPR_ADDRESS',N'LastUpdateUserID'),
    (N'UPR_ADDRESS',N'PrimaryInd'),
    (N'UPR_ADDRESS',N'UPRAddressID'),
    (N'UPR_ADDRESS',N'UPRID'),
    (N'UPR_CLOSURE',N'AncestorUPRID'),
    (N'UPR_CLOSURE',N'DescendantUPRID'),
    (N'UPR_CLOSURE',N'Level'),
    (N'UPR_CONTACT',N'ContactID'),
    (N'UPR_CONTACT',N'CreationDate'),
    (N'UPR_CONTACT',N'CreationUserID'),
    (N'UPR_CONTACT',N'DeletedInd'),
    (N'UPR_CONTACT',N'EffectiveDate'),
    (N'UPR_CONTACT',N'EndDate'),
    (N'UPR_CONTACT',N'LastUpdateDate'),
    (N'UPR_CONTACT',N'LastUpdateUserID'),
    (N'UPR_CONTACT',N'RoleTypeID'),
    (N'UPR_CONTACT',N'UPRContactID'),
    (N'UPR_CONTACT',N'UPRID');
/* Columns the loader supplies on INSERT; any other required column must have a default. */
DECLARE @SuppliedColumns TABLE(TableName SYSNAME,ColumnName SYSNAME,PRIMARY KEY(TableName,ColumnName));
INSERT @SuppliedColumns(TableName,ColumnName) VALUES
    (N'ADDRESS',N'City'),
    (N'ADDRESS',N'CreationDate'),
    (N'ADDRESS',N'CreationUserID'),
    (N'ADDRESS',N'DeletedInd'),
    (N'ADDRESS',N'LastUpdateDate'),
    (N'ADDRESS',N'LastUpdateUserID'),
    (N'ADDRESS',N'NormalizedAddress'),
    (N'ADDRESS',N'State'),
    (N'ADDRESS',N'StreetName'),
    (N'ADDRESS',N'StreetNumber'),
    (N'ADDRESS',N'StreetType'),
    (N'ADDRESS',N'XCoordinate'),
    (N'ADDRESS',N'YCoordinate'),
    (N'ADDRESS',N'ZipCode'),
    (N'BUILDING',N'BuildingName'),
    (N'BUILDING',N'CreationDate'),
    (N'BUILDING',N'CreationUserID'),
    (N'BUILDING',N'DeletedInd'),
    (N'BUILDING',N'LastUpdateDate'),
    (N'BUILDING',N'LastUpdateUserID'),
    (N'BUILDING',N'StatusCode'),
    (N'BUILDING',N'UPRID'),
    (N'BUILDING',N'YearBuilt'),
    (N'COMPLEX',N'CommunityName'),
    (N'COMPLEX',N'CreationDate'),
    (N'COMPLEX',N'CreationUserID'),
    (N'COMPLEX',N'DeletedInd'),
    (N'COMPLEX',N'LastUpdateDate'),
    (N'COMPLEX',N'LastUpdateUserID'),
    (N'COMPLEX',N'PropertyTypeID'),
    (N'COMPLEX',N'StatusCode'),
    (N'COMPLEX',N'UPRID'),
    (N'CONDO',N'CreationDate'),
    (N'CONDO',N'CreationUserID'),
    (N'CONDO',N'DeletedInd'),
    (N'CONDO',N'LastUpdateDate'),
    (N'CONDO',N'LastUpdateUserID'),
    (N'CONDO',N'OwnerName'),
    (N'CONDO',N'StatusCode'),
    (N'CONDO',N'UPRID'),
    (N'CONTACT',N'ContactTypeID'),
    (N'CONTACT',N'CreationDate'),
    (N'CONTACT',N'CreationUserID'),
    (N'CONTACT',N'DeletedInd'),
    (N'CONTACT',N'LastUpdateDate'),
    (N'CONTACT',N'LastUpdateUserID'),
    (N'CONTACT',N'OrganizationName'),
    (N'CONTACT',N'StatusCode'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'IdentifierType'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'IdentifierValue'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'SourceSystem'),
    (N'EXTERNAL_IDENTIFIER_XREF',N'UPRID'),
    (N'PROPERTY',N'CondoUnitInd'),
    (N'PROPERTY',N'CreationDate'),
    (N'PROPERTY',N'CreationUserID'),
    (N'PROPERTY',N'DeletedInd'),
    (N'PROPERTY',N'LastUpdateDate'),
    (N'PROPERTY',N'LastUpdateUserID'),
    (N'PROPERTY',N'OwnerName'),
    (N'PROPERTY',N'Parcel'),
    (N'PROPERTY',N'PropertyName'),
    (N'PROPERTY',N'PropertyTypeID'),
    (N'PROPERTY',N'StatusCode'),
    (N'PROPERTY',N'UPRID'),
    (N'REF_ADDRESSROLE',N'AddressRoleCode'),
    (N'REF_ADDRESSROLE',N'CreationDate'),
    (N'REF_ADDRESSROLE',N'CreationUserID'),
    (N'REF_ADDRESSROLE',N'Description'),
    (N'REF_ADDRESSROLE',N'LastUpdateDate'),
    (N'REF_ADDRESSROLE',N'LastUpdateUserID'),
    (N'REF_CONTACTTYPE',N'ContactTypeCode'),
    (N'REF_CONTACTTYPE',N'CreationDate'),
    (N'REF_CONTACTTYPE',N'CreationUserID'),
    (N'REF_CONTACTTYPE',N'Description'),
    (N'REF_CONTACTTYPE',N'LastUpdateDate'),
    (N'REF_CONTACTTYPE',N'LastUpdateUserID'),
    (N'REF_ENTITYTYPE',N'CreationDate'),
    (N'REF_ENTITYTYPE',N'CreationUserID'),
    (N'REF_ENTITYTYPE',N'Description'),
    (N'REF_ENTITYTYPE',N'LastUpdateDate'),
    (N'REF_ENTITYTYPE',N'LastUpdateUserID'),
    (N'REF_PROPERTYTYPE',N'AllowsBuildings'),
    (N'REF_PROPERTYTYPE',N'AllowsUnits'),
    (N'REF_PROPERTYTYPE',N'CreationDate'),
    (N'REF_PROPERTYTYPE',N'CreationUserID'),
    (N'REF_PROPERTYTYPE',N'DeletedInd'),
    (N'REF_PROPERTYTYPE',N'LastUpdateDate'),
    (N'REF_PROPERTYTYPE',N'LastUpdateUserID'),
    (N'REF_PROPERTYTYPE',N'PropertyTypeCode'),
    (N'REF_PROPERTYTYPE',N'PropertyTypeName'),
    (N'REF_ROLETYPE',N'CreationDate'),
    (N'REF_ROLETYPE',N'CreationUserID'),
    (N'REF_ROLETYPE',N'Description'),
    (N'REF_ROLETYPE',N'LastUpdateDate'),
    (N'REF_ROLETYPE',N'LastUpdateUserID'),
    (N'REF_ROLETYPE',N'RoleTypeCode'),
    (N'UNIT',N'CreationDate'),
    (N'UNIT',N'CreationUserID'),
    (N'UNIT',N'DeletedInd'),
    (N'UNIT',N'LastUpdateDate'),
    (N'UNIT',N'LastUpdateUserID'),
    (N'UNIT',N'StatusCode'),
    (N'UNIT',N'UPRID'),
    (N'UNIT',N'UnitNumber'),
    (N'UPR',N'AccountNumber'),
    (N'UPR',N'CreationDate'),
    (N'UPR',N'CreationUserID'),
    (N'UPR',N'DeletedInd'),
    (N'UPR',N'EntityTypeID'),
    (N'UPR',N'LastUpdateDate'),
    (N'UPR',N'LastUpdateUserID'),
    (N'UPR',N'ParentUPRID'),
    (N'UPR',N'StatusCode'),
    (N'UPRMATCHREVIEW_Q',N'Decision'),
    (N'UPRMATCHREVIEW_Q',N'IncomingSourceSystem'),
    (N'UPRMATCHREVIEW_Q',N'MA_Account'),
    (N'UPRMATCHREVIEW_Q',N'MA_NormalizedIncomingAddress'),
    (N'UPRMATCHREVIEW_Q',N'MA_ParcelID'),
    (N'UPRMATCHREVIEW_Q',N'ProcessingTimestamp'),
    (N'UPRMATCHREVIEW_Q',N'ReasonForNoMatch'),
    (N'UPRMATCHREVIEW_Q',N'ReviewStatus'),
    (N'UPRMATCHREVIEW_Q',N'SDAT_AccountNumber'),
    (N'UPRMATCHREVIEW_Q',N'SDAT_NormalizedIncomingAddress'),
    (N'UPRMATCHREVIEW_Q',N'SDAT_ParcelID'),
    (N'UPRMATCHREVIEW_Q',N'UPRID'),
    (N'UPRSTATUSHISTORY',N'ChangeReason'),
    (N'UPRSTATUSHISTORY',N'ChangeSource'),
    (N'UPRSTATUSHISTORY',N'LastUpdated'),
    (N'UPRSTATUSHISTORY',N'NewStatusCode'),
    (N'UPRSTATUSHISTORY',N'Notes'),
    (N'UPRSTATUSHISTORY',N'OldStatusCode'),
    (N'UPRSTATUSHISTORY',N'Owner'),
    (N'UPRSTATUSHISTORY',N'ParcelID'),
    (N'UPRSTATUSHISTORY',N'PropertyTypeCode'),
    (N'UPRSTATUSHISTORY',N'SDATAccountNumber'),
    (N'UPRSTATUSHISTORY',N'UPRID'),
    (N'UPRSTATUSHISTORY',N'UpdatedBy'),
    (N'UPR_ADDRESS',N'AddressID'),
    (N'UPR_ADDRESS',N'AddressRoleID'),
    (N'UPR_ADDRESS',N'CreationDate'),
    (N'UPR_ADDRESS',N'CreationUserID'),
    (N'UPR_ADDRESS',N'DeletedInd'),
    (N'UPR_ADDRESS',N'EffectiveDate'),
    (N'UPR_ADDRESS',N'LastUpdateDate'),
    (N'UPR_ADDRESS',N'LastUpdateUserID'),
    (N'UPR_ADDRESS',N'PrimaryInd'),
    (N'UPR_ADDRESS',N'UPRID'),
    (N'UPR_CLOSURE',N'AncestorUPRID'),
    (N'UPR_CLOSURE',N'DescendantUPRID'),
    (N'UPR_CLOSURE',N'Level'),
    (N'UPR_CONTACT',N'ContactID'),
    (N'UPR_CONTACT',N'CreationDate'),
    (N'UPR_CONTACT',N'CreationUserID'),
    (N'UPR_CONTACT',N'DeletedInd'),
    (N'UPR_CONTACT',N'EffectiveDate'),
    (N'UPR_CONTACT',N'LastUpdateDate'),
    (N'UPR_CONTACT',N'LastUpdateUserID'),
    (N'UPR_CONTACT',N'RoleTypeID'),
    (N'UPR_CONTACT',N'UPRID');
DECLARE @LayoutIssues TABLE(TableName SYSNAME,ColumnName SYSNAME,Issue NVARCHAR(200));
INSERT @LayoutIssues(TableName,ColumnName,Issue)
SELECT e.TableName,e.ColumnName,N'Column used by the loader is missing (renamed?)'
FROM @LoaderColumns e
WHERE COL_LENGTH(N'dbo.'+e.TableName,e.ColumnName) IS NULL
UNION ALL
SELECT t.name,c.name,N'Required column (NOT NULL, no default) that the loader does not fill'
FROM sys.tables t
INNER JOIN sys.columns c ON c.object_id=t.object_id
WHERE t.schema_id=SCHEMA_ID(N'dbo')
  AND t.name IN(SELECT TableName FROM @SuppliedColumns)
  AND c.is_nullable=0 AND c.is_identity=0 AND c.is_computed=0 AND c.default_object_id=0
  AND c.system_type_id<>189 AND c.generated_always_type=0
  AND NOT EXISTS(SELECT 1 FROM @SuppliedColumns s WHERE s.TableName=t.name AND s.ColumnName=c.name);
/* R18: the client renamed PROPERTY.CondoUnitNullFlag (R16/R17) to CondoUnitInd on
   2026-12-09. Name the one-line fix; the values are kept by sp_rename. */
IF COL_LENGTH(N'dbo.PROPERTY',N'CondoUnitInd') IS NULL AND COL_LENGTH(N'dbo.PROPERTY',N'CondoUnitNullFlag') IS NOT NULL
    INSERT @LayoutIssues(TableName,ColumnName,Issue)
    VALUES(N'PROPERTY',N'CondoUnitNullFlag',
        N'Renamed CondoUnitInd (12/9 layout). Run: EXEC sp_rename N''dbo.PROPERTY.CondoUnitNullFlag'', N''CondoUnitInd'', N''COLUMN'';');
IF EXISTS(SELECT 1 FROM @LayoutIssues)
BEGIN
    SELECT TableName,ColumnName,Issue FROM @LayoutIssues ORDER BY TableName,ColumnName;
    RAISERROR('Record layout check FAILED - see the TableName/ColumnName/Issue grid. Nothing was changed. The rest of this script is skipped.',16,1);
    /* Compile-only for the remaining batches: no function, column or row change. */
    SET NOEXEC ON;
END
ELSE
    PRINT N'Record layout check passed.';
/* RECORD_LAYOUT_PREFLIGHT_END */
GO

/* ---- Inline normalization functions (same helpers as legacy flat load) ---- */
CREATE OR ALTER FUNCTION dbo.fn_UPR_StdStreetToken (@token NVARCHAR(50))
RETURNS NVARCHAR(10)
AS
BEGIN
    RETURN CASE UPPER(LTRIM(RTRIM(@token)))
        WHEN N'STREET' THEN N'ST'  WHEN N'ST' THEN N'ST'
        WHEN N'AVENUE' THEN N'AVE' WHEN N'AVE' THEN N'AVE'
        WHEN N'ROAD'   THEN N'RD'  WHEN N'RD'  THEN N'RD'
        WHEN N'LANE'   THEN N'LN'  WHEN N'LN'  THEN N'LN'
        WHEN N'COURT'  THEN N'CT'  WHEN N'CT'  THEN N'CT'
        WHEN N'DRIVE'  THEN N'DR'  WHEN N'DR'  THEN N'DR'
        WHEN N'BOULEVARD' THEN N'BLVD' WHEN N'BLVD' THEN N'BLVD' WHEN N'BLV' THEN N'BLVD'
        WHEN N'PLACE'  THEN N'PL'  WHEN N'PL'  THEN N'PL'
        WHEN N'WAY' THEN N'WAY' WHEN N'CIRCLE' THEN N'CIR' WHEN N'CIR' THEN N'CIR'
        WHEN N'TERRACE' THEN N'TER' WHEN N'TER' THEN N'TER'
        WHEN N'PARKWAY' THEN N'PKWY' WHEN N'PKWY' THEN N'PKWY'
        WHEN N'HIGHWAY' THEN N'HWY' WHEN N'HWY' THEN N'HWY'
        WHEN N'TRAIL' THEN N'TRL' WHEN N'TRL' THEN N'TRL'
        WHEN N'SQUARE' THEN N'SQ' WHEN N'SQ' THEN N'SQ'
        ELSE NULLIF(UPPER(LTRIM(RTRIM(@token))), N'')
    END;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeAddressLine (@line NVARCHAR(300))
RETURNS NVARCHAR(200)
AS
BEGIN
    DECLARE @s NVARCHAR(300) = UPPER(LTRIM(RTRIM(ISNULL(@line, N''))));
    IF @s = N'' RETURN N'';

    DECLARE @lastSpace INT = CHARINDEX(N' ', REVERSE(@s));
    IF @lastSpace > 0
    BEGIN
        DECLARE @lastToken NVARCHAR(50) = RIGHT(@s, @lastSpace - 1);
        DECLARE @prefix NVARCHAR(250) = LEFT(@s, LEN(@s) - @lastSpace);
        SET @s = LTRIM(RTRIM(@prefix + N' ' + ISNULL(dbo.fn_UPR_StdStreetToken(@lastToken), N'')));
    END

    RETURN LTRIM(RTRIM(REPLACE(REPLACE(@s, N'  ', N' '), N'  ', N' ')));
END;
GO

/* Preserve supported source ZIP formats; never manufacture missing digits. */
CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeZipCode (@zip NVARCHAR(20))
RETURNS NVARCHAR(10)
AS
BEGIN
    DECLARE @raw NVARCHAR(20) = NULLIF(LTRIM(RTRIM(@zip)), N'');
    IF @raw NOT LIKE N'%[^0-9]%' AND LEN(@raw) = 9
        RETURN LEFT(@raw, 5) + N'-' + RIGHT(@raw, 4);
    IF LEN(@raw) = 5 AND @raw NOT LIKE N'%[^0-9]%'
        RETURN @raw;
    IF LEN(@raw) = 10 AND @raw LIKE N'[0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]'
        RETURN @raw;
    RETURN NULL;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_UPR_IsValidZipCode (@zip NVARCHAR(20))
RETURNS BIT
AS
BEGIN
    DECLARE @n NVARCHAR(10) = dbo.fn_UPR_NormalizeZipCode(@zip);
    IF @n = N'00000' RETURN 0;
    IF @n LIKE N'[0-9][0-9][0-9][0-9][0-9]'
       OR @n LIKE N'[0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]'
        RETURN 1;
    RETURN 0;
END;
GO

/* Strip leading zeros from numeric street numbers - 02456 -> 2456 */
CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeStreetNumber (@streetNumber NVARCHAR(20))
RETURNS NVARCHAR(20)
AS
BEGIN
    /* Tab, CR, LF and non-breaking space are not removed by LTRIM/RTRIM. */
    DECLARE @s NVARCHAR(20) = LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(
        ISNULL(@streetNumber, N''), NCHAR(9), N' '), NCHAR(10), N' '), NCHAR(13), N' '), NCHAR(160), N' ')));
    IF @s = N'' RETURN N'';

    /* Pure digits: 02456 -> 2456 */
    IF @s NOT LIKE N'%[^0-9]%'
    BEGIN
        DECLARE @n BIGINT = TRY_CONVERT(BIGINT, @s);
        IF @n IS NOT NULL AND @n > 0
            RETURN CONVERT(NVARCHAR(20), @n);
        RETURN @s;
    END

    /* Leading-zero digit prefix before letters/suffix - 012A -> 12A */
    WHILE LEN(@s) > 1
      AND LEFT(@s, 1) = N'0'
      AND SUBSTRING(@s, 2, 1) LIKE N'[0-9]'
        SET @s = SUBSTRING(@s, 2, LEN(@s) - 1);

    RETURN @s;
END;
GO

/* Preserve long identifiers; pad short numeric MA/SDAT accounts to eight digits. */
CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeSDATAccount (@acct NVARCHAR(50))
RETURNS NVARCHAR(50)
AS
BEGIN
    DECLARE @s NVARCHAR(50) = NULLIF(LTRIM(RTRIM(ISNULL(@acct, N''))), N'');
    IF @s IS NULL RETURN NULL;
    DECLARE @digits NVARCHAR(50) = REPLACE(REPLACE(@s, N'-', N''), N' ', N'');
    IF @digits <> N'' AND @digits NOT LIKE N'%[^0-9]%'
    BEGIN
        IF LEN(@digits) < 8 RETURN REPLICATE(N'0', 8 - LEN(@digits)) + @digits;
        RETURN @digits;
    END;
    RETURN @s;
END;
GO

/* Reject placeholder/bad street numbers (e.g. 0) - UQ_UPropertyRecords_Address */
CREATE OR ALTER FUNCTION dbo.fn_UPR_IsValidStreetNumber (@streetNumber NVARCHAR(20))
RETURNS BIT
AS
BEGIN
    DECLARE @s NVARCHAR(20) = dbo.fn_UPR_NormalizeStreetNumber(@streetNumber);
    IF @s = N'' OR @s = N'0' RETURN 0;
    DECLARE @n INT = TRY_CONVERT(INT, @s);
    IF @n IS NOT NULL AND @n <= 0 RETURN 0;
    RETURN 1;
END;
GO

/* R15: spelling-tolerant street key used only to match an SDAT row to MA rows
   of the SAME account: base street number (822-H -> 822) + street name without
   spaces/punctuation and without a leading or trailing direction word
   (MC AULIFFE = MCAULIFFE, W OLD BALTIMORE = OLD BALTIMORE). */
CREATE OR ALTER FUNCTION dbo.fn_UPR_LooseStreetKey (@number NVARCHAR(40), @name NVARCHAR(200))
RETURNS NVARCHAR(260)
AS
BEGIN
    DECLARE @num NVARCHAR(40) = ISNULL(dbo.fn_UPR_NormalizeStreetNumber(@number), N'');
    SET @num = LEFT(@num, PATINDEX(N'%[^0-9]%', @num + N'x') - 1);
    IF @num = N'' OR @num = N'0' RETURN NULL;
    DECLARE @n NVARCHAR(220) = UPPER(REPLACE(REPLACE(REPLACE(REPLACE(ISNULL(@name, N''),
        N'.', N' '), N',', N' '), N'-', N' '), N'''', N''));
    SET @n = LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(@n, N'  ', N' '), N'  ', N' '), N'  ', N' ')));
    DECLARE @first NVARCHAR(220) = LEFT(@n, CHARINDEX(N' ', @n + N' ') - 1);
    IF @first IN (N'N', N'S', N'E', N'W', N'NE', N'NW', N'SE', N'SW', N'NORTH', N'SOUTH', N'EAST', N'WEST')
       AND LEN(@n) > LEN(@first)
        SET @n = LTRIM(SUBSTRING(@n, LEN(@first) + 2, 220));
    DECLARE @last NVARCHAR(220) = RIGHT(@n, CHARINDEX(N' ', REVERSE(N' ' + @n)) - 1);
    IF @last IN (N'N', N'S', N'E', N'W', N'NE', N'NW', N'SE', N'SW', N'NORTH', N'SOUTH', N'EAST', N'WEST')
       AND LEN(@n) > LEN(@last)
        SET @n = RTRIM(LEFT(@n, LEN(@n) - LEN(@last)));
    SET @n = REPLACE(@n, N' ', N'');
    IF @n = N'' RETURN NULL;
    RETURN @num + N'|' + @n;
END;
GO

/* Real ParcelID only - reject blank / all-zeros placeholders (0000, 0, 00000) that
   falsely collide thousands of distinct properties on UQ_UPropertyRecords_ParcelID */
CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeParcelID (@parcel NVARCHAR(50))
RETURNS NVARCHAR(50)
AS
BEGIN
    DECLARE @p NVARCHAR(50) = NULLIF(LTRIM(RTRIM(ISNULL(@parcel, N''))), N'');
    IF @p IS NULL RETURN NULL;
    /* all zeros / numeric zero -> not a real parcel */
    IF @p NOT LIKE N'%[^0]%' RETURN NULL;
    IF TRY_CONVERT(BIGINT, @p) = 0 RETURN NULL;
    RETURN @p;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_UPR_IsValidParcelID (@parcel NVARCHAR(50))
RETURNS BIT
AS
BEGIN
    IF dbo.fn_UPR_NormalizeParcelID(@parcel) IS NULL RETURN 0;
    RETURN 1;
END;
GO

/* Prefer 8-digit numeric SDAT-style accounts over alphanumeric / short keys */
CREATE OR ALTER FUNCTION dbo.fn_UPR_IsPreferredAccount (@acct NVARCHAR(50))
RETURNS BIT
AS
BEGIN
    DECLARE @n NVARCHAR(50) = dbo.fn_UPR_NormalizeSDATAccount(NULLIF(LTRIM(RTRIM(@acct)), N''));
    IF @n IS NULL RETURN 0;
    IF @n LIKE N'[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' AND LEN(@n) = 8 RETURN 1;
    RETURN 0;
END;
GO

/* Address quality score 0-4 for MA vs SDAT reconciliation on mismatch */
CREATE OR ALTER FUNCTION dbo.fn_UPR_AddressQualityScore (
    @StreetNumber NVARCHAR(20),
    @StreetName NVARCHAR(150),
    @City NVARCHAR(100),
    @ZipCode NVARCHAR(10)
)
RETURNS INT
AS
BEGIN
    DECLARE @s INT = 0;
    IF dbo.fn_UPR_IsValidStreetNumber(@StreetNumber) = 1 SET @s = @s + 1;
    IF NULLIF(UPPER(LTRIM(RTRIM(@StreetName))), N'') IS NOT NULL SET @s = @s + 1;
    IF NULLIF(UPPER(LTRIM(RTRIM(@City))), N'') IS NOT NULL SET @s = @s + 1;
    IF dbo.fn_UPR_IsValidZipCode(@ZipCode) = 1 SET @s = @s + 1;
    RETURN @s;
END;
GO

/* DDL CK_UPropertyRecords_State: LEN=2, uppercase A-Z only */
CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeState (
    @state NVARCHAR(10), @default CHAR(2)
)
RETURNS CHAR(2)
AS
BEGIN
    DECLARE @s CHAR(2) = UPPER(LTRIM(RTRIM(ISNULL(@state, N''))));
    IF LEN(@s) = 2 AND @s NOT LIKE N'%[^A-Z]%'
        RETURN @s;
    RETURN @default;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_UPR_NormalizeFullAddressLine (
    @line NVARCHAR(300), @city NVARCHAR(100), @zip NVARCHAR(10)
)
RETURNS NVARCHAR(300)
AS
BEGIN
    RETURN LTRIM(RTRIM(
        ISNULL(dbo.fn_UPR_NormalizeAddressLine(@line), N'') + N' ' +
        UPPER(LTRIM(RTRIM(ISNULL(@city, N'')))) + N' ' +
        ISNULL(LEFT(REPLACE(dbo.fn_UPR_NormalizeZipCode(@zip), N'-', N''), 5), N'')
    ));
END;
GO


/* ========================================================================
   SCHEMA ENSURE BATCH
   Must run in its own batch (before GO) because the main batch reads
   SDATIncomingTableX1.CondoUnit and UPR_CLOSURE.Level. A column added in the same batch that
   reads it fails with "Invalid column name".
   ======================================================================== */
SET NOCOUNT ON;

IF OBJECT_ID(N'dbo.SDATIncomingTableX1', N'U') IS NOT NULL
   AND COL_LENGTH(N'dbo.SDATIncomingTableX1', N'CondoUnit') IS NULL
BEGIN
    ALTER TABLE dbo.SDATIncomingTableX1 ADD CondoUnit NVARCHAR(50) NULL;
    PRINT N'Schema: added CondoUnit NVARCHAR(50) NULL to dbo.SDATIncomingTableX1.';
END;
/* R15: the MA street number suffix (822-H). Present in the client MA layout. */
IF OBJECT_ID(N'dbo.MAIncomingTableX1', N'U') IS NOT NULL
   AND COL_LENGTH(N'dbo.MAIncomingTableX1', N'StreetSuffix') IS NULL
BEGIN
    ALTER TABLE dbo.MAIncomingTableX1 ADD StreetSuffix NVARCHAR(10) NULL;
    PRINT N'Schema: added StreetSuffix NVARCHAR(10) NULL to dbo.MAIncomingTableX1.';
END;

/* Existing databases: add without a guessed default. Step 12 backfills the
   actual pair distances without changing the column definition afterward. */
IF OBJECT_ID(N'dbo.UPR_CLOSURE', N'U') IS NOT NULL
   AND COL_LENGTH(N'dbo.UPR_CLOSURE', N'Level') IS NULL
BEGIN
    ALTER TABLE dbo.UPR_CLOSURE ADD [Level] INT NULL;
    PRINT N'Schema: added UPR_CLOSURE.Level; Step 12 will populate it.';
END;
GO

/* ========================================================================
   MAIN LOAD BATCH - hierarchical UPR write
   ======================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

/* Results tab shows the statistical report. Set to 1 to also list every
   staged source row and every audited row change (very large on full loads). */
DECLARE @ShowDetailResults BIT = 0;
/* C Number building validation and SDAT match review grids (R11). */
DECLARE @ShowCNumberReview BIT = 1;
/* R15: list every row sent to Review_Q with its source record ID and reason. */
DECLARE @ShowReviewDetail BIT = 1;

DECLARE @RunUser     NVARCHAR(100) = SUSER_SNAME();
DECLARE @AuditUser   NVARCHAR(100) = LEFT(COALESCE(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(128), SUSER_SNAME()))), N''), N'SYSTEM'),100);
/* Truncated to the second: assigning SYSDATETIME() to DATETIME2(0) ROUNDS,
   which can produce a timestamp in the future and trip <= SYSDATETIME() checks */
DECLARE @Now         DATETIME2(0)  = CONVERT(DATETIME2(0), CONVERT(VARCHAR(19), SYSDATETIME(), 126));
/* Record metadata (CreationDate/LastUpdateDate) on entity tables: UTC, as the
   client layout defaults. One value per run keeps the two dates equal on insert. */
DECLARE @NowUtc      DATETIME2(0)  = CONVERT(DATETIME2(0), CONVERT(VARCHAR(19), SYSUTCDATETIME(), 126));
DECLARE @BatchStart  DATETIME2(0)  = SYSDATETIME();
DECLARE @AuditRunID UNIQUEIDENTIFIER = NEWID();
DECLARE @PreviousAuditRun SQL_VARIANT = SESSION_CONTEXT(N'UPR_AuditRunID');
DECLARE @SummaryEntityID INT;
/* Use only these two known column names. No schema migration is performed. */
DECLARE @AuditNewColumn SYSNAME = CASE
    WHEN COL_LENGTH(N'dbo.AuditLog',N'NewValue') IS NOT NULL THEN N'NewValue'
    WHEN COL_LENGTH(N'dbo.AuditLog',N'NewValues') IS NOT NULL THEN N'NewValues' END;
DECLARE @ErrorMessage NVARCHAR(500);
DECLARE @PreflightErrors NVARCHAR(MAX) = N'';

DECLARE @MARead INT = 0, @SDATRead INT = 0, @StageRows INT = 0;
DECLARE @ValidRows INT = 0, @InvalidRows INT = 0, @ReviewInserted INT = 0;
DECLARE @ParentInserted INT = 0, @ComplexInserted INT = 0, @PropertyInserted INT = 0, @CondoInserted INT = 0;
DECLARE @BuildingInserted INT = 0, @UnitInserted INT = 0, @AddressInserted INT = 0;
DECLARE @ContactInserted INT = 0, @UPRContactInserted INT = 0;
DECLARE @XrefInserted INT = 0, @ClosureRows INT = 0, @StatusHistInserted INT = 0, @AuditInserted INT = 0;
DECLARE @ComplexGroups INT = 0, @PropertyGroups INT = 0, @CondoGroups INT = 0, @ParentSkipped INT = 0;
DECLARE @CNumberGroups INT = 0, @CNumberBuildings INT = 0, @CNumberBuildingsValidated INT = 0;
DECLARE @CNumberSdatMatched INT = 0, @CNumberSdatAssigned INT = 0;
DECLARE @UnitAccountsSet INT = 0, @UnitOwnerContacts INT = 0;

DECLARE @EtComplex INT, @EtProperty INT, @EtBuilding INT, @EtUnit INT, @EtCondo INT;
DECLARE @RoleOwner INT, @AddrPhysical INT, @CtOrg INT;

IF @@TRANCOUNT <> 0
BEGIN
    /* RAISERROR leaves a caller transaction intact even with XACT_ABORT ON. */
    RAISERROR ('Run the loader outside an existing transaction.', 16, 1);
    RETURN;
END;
BEGIN TRY

/* Core client schema: optional support objects are never bound statically.
   If an optional object is present but incomplete, report that condition rather
   than treating corrupted installation metadata as an absent extension. */
IF OBJECT_ID(N'dbo.AuditLog',N'U') IS NULL
 OR EXISTS(SELECT 1 FROM (VALUES(N'AuditID'),(N'UPRID'),(N'EntityNameID'),(N'EntityRecordID'),
    (N'OperationType'),(N'UpdatedBy'),(N'LastUpdated'),(N'OldValues')) v(ColumnName)
    WHERE COL_LENGTH(N'dbo.AuditLog',v.ColumnName) IS NULL)
 OR @AuditNewColumn IS NULL
 OR COL_LENGTH(N'dbo.REF_ENTITY_IDENTIFICATION',N'EntityID') IS NULL
 OR COL_LENGTH(N'dbo.REF_ENTITY_IDENTIFICATION',N'EntityName') IS NULL
 OR COL_LENGTH(N'dbo.UPR_CLOSURE',N'AncestorUPRID') IS NULL
    THROW 50004,'Expected the client AuditLog columns, entity dictionary and original closure column names. Run check_upr_client_schema.sql for details.',1;
IF COL_LENGTH(N'dbo.AuditLog',N'NewValue') IS NOT NULL
 AND COL_LENGTH(N'dbo.AuditLog',N'NewValues') IS NOT NULL
    THROW 50004,'AuditLog contains both NewValue and NewValues. Confirm the intended payload column before loading; no column was changed.',1;
PRINT N'Audit payload column: dbo.AuditLog.' + QUOTENAME(@AuditNewColumn);
/* AUDIT_INSERT_PREFLIGHT_BEGIN
   An omitted NOT NULL column without a default would fail only at Step14.
   Check the real table, including client-added columns, before loading rows. */
IF EXISTS(SELECT 1 FROM sys.columns c
    WHERE c.object_id=OBJECT_ID(N'dbo.AuditLog') AND c.is_nullable=0
      AND c.is_identity=0 AND c.is_computed=0 AND c.default_object_id=0
      AND c.system_type_id<>189 AND c.generated_always_type=0
      AND c.name NOT IN(N'EntityNameID',N'EntityRecordID',N'OperationType',N'UpdatedBy',N'LastUpdated',N'CreationUserID',N'CreationDate',N'LastUpdateUserID',N'LastUpdateDate',@AuditNewColumn))
BEGIN
    SELECT c.name AS UnsuppliedRequiredAuditColumn,TYPE_NAME(c.system_type_id) AS DataType
    FROM sys.columns c
    WHERE c.object_id=OBJECT_ID(N'dbo.AuditLog') AND c.is_nullable=0
      AND c.is_identity=0 AND c.is_computed=0 AND c.default_object_id=0
      AND c.system_type_id<>189 AND c.generated_always_type=0
      AND c.name NOT IN(N'EntityNameID',N'EntityRecordID',N'OperationType',N'UpdatedBy',N'LastUpdated',N'CreationUserID',N'CreationDate',N'LastUpdateUserID',N'LastUpdateDate',@AuditNewColumn);
    THROW 50004,'AuditLog has a required column the summary INSERT cannot supply. See UnsuppliedRequiredAuditColumn; business loading has not started.',1;
END;
IF NOT EXISTS(SELECT 1 FROM sys.columns c
    WHERE c.object_id=OBJECT_ID(N'dbo.AuditLog') AND c.name=N'AuditID'
      AND c.is_identity=1 AND c.system_type_id=56)
    THROW 50004,'AuditLog.AuditID must use the supplied INT IDENTITY layout. Business loading has not started.',1;
IF EXISTS(SELECT 1 FROM sys.columns c
    WHERE c.object_id=OBJECT_ID(N'dbo.AuditLog')
      AND c.name IN(N'UPRID',N'OldValues',N'EntityNameID',N'EntityRecordID',N'OperationType',N'UpdatedBy',N'LastUpdated',N'CreationUserID',N'CreationDate',N'LastUpdateUserID',N'LastUpdateDate',@AuditNewColumn)
      AND (c.is_identity=1 OR c.is_computed=1 OR c.system_type_id=189 OR c.generated_always_type<>0))
    THROW 50004,'AuditLog summary target includes a generated or computed column; business loading has not started.',1;
/* AUDIT_INSERT_PREFLIGHT_END */

/* Loader-owned auditing must not duplicate an existing audit writer or allow
   an older JSON-producing trigger to add unreadable events. Retain every trigger;
   report conflicts before any business writes instead of disabling client code. */
IF EXISTS(SELECT 1 FROM sys.triggers tr
    WHERE tr.is_disabled=0 AND tr.parent_class=1 AND OBJECT_SCHEMA_NAME(tr.parent_id)=N'dbo'
      AND OBJECT_NAME(tr.parent_id) IN (N'REF_ENTITYTYPE',N'REF_PROPERTYTYPE',N'REF_ROLETYPE',N'REF_ADDRESSROLE',N'REF_CONTACTTYPE',N'UPR',N'ADDRESS',N'COMPLEX',N'PROPERTY',N'CONDO',N'BUILDING',N'UNIT',N'CONTACT',N'UPR_ADDRESS',N'UPR_CONTACT',N'EXTERNAL_IDENTIFIER_XREF',N'UPR_CLOSURE',N'UPRMATCHREVIEW_Q',N'UPRSTATUSHISTORY',N'AuditLog',N'REF_ENTITY_IDENTIFICATION')
      AND (OBJECT_DEFINITION(tr.object_id) IS NULL OR OBJECT_DEFINITION(tr.object_id) LIKE N'%FOR JSON%'
        OR OBJECT_DEFINITION(tr.object_id) LIKE N'%AuditLog%' OR OBJECT_DEFINITION(tr.object_id) LIKE N'%AUDIT_LOG%'))
BEGIN
    SELECT tr.name AS AuditTriggerToReview,OBJECT_NAME(tr.parent_id) AS TableName,
        OBJECT_DEFINITION(tr.object_id) AS TriggerDefinition
    FROM sys.triggers tr
    WHERE tr.is_disabled=0 AND tr.parent_class=1 AND OBJECT_SCHEMA_NAME(tr.parent_id)=N'dbo'
      AND OBJECT_NAME(tr.parent_id) IN (N'REF_ENTITYTYPE',N'REF_PROPERTYTYPE',N'REF_ROLETYPE',N'REF_ADDRESSROLE',N'REF_CONTACTTYPE',N'UPR',N'ADDRESS',N'COMPLEX',N'PROPERTY',N'CONDO',N'BUILDING',N'UNIT',N'CONTACT',N'UPR_ADDRESS',N'UPR_CONTACT',N'EXTERNAL_IDENTIFIER_XREF',N'UPR_CLOSURE',N'UPRMATCHREVIEW_Q',N'UPRSTATUSHISTORY',N'AuditLog',N'REF_ENTITY_IDENTIFICATION')
      AND (OBJECT_DEFINITION(tr.object_id) IS NULL OR OBJECT_DEFINITION(tr.object_id) LIKE N'%FOR JSON%'
        OR OBJECT_DEFINITION(tr.object_id) LIKE N'%AuditLog%' OR OBJECT_DEFINITION(tr.object_id) LIKE N'%AUDIT_LOG%');
    THROW 50004,'Existing audit-writing or unreadable triggers require review before loader-owned auditing. No trigger was changed.',1;
END;
EXEC sys.sp_set_session_context @key = N'UPR_AuditRunID', @value = @AuditRunID;

PRINT N'================================================================';
PRINT N'UPR hierarchical load starting: ' + CONVERT(NVARCHAR(30), @BatchStart, 121);
PRINT N'Staging rules: MA-FIRST-2026-09-15';
PRINT N'Parcel rules: OPTIONAL-PARCEL-2026-09-16';
PRINT N'Coordinate rules: SOURCE-PAIR-2026-09-16';
PRINT N'Duplicate rules: MA-SDAT-OVERLAP-2026-09-23';
PRINT N'================================================================';

/* ============================================================================
   0. PREFLIGHT - required hierarchical tables
   ============================================================================ */
PRINT N'Step 0: Preflight required tables...';

IF OBJECT_ID(N'dbo.REF_ENTITYTYPE', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'REF_ENTITYTYPE; ';
IF OBJECT_ID(N'dbo.REF_PROPERTYTYPE', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'REF_PROPERTYTYPE; ';
IF OBJECT_ID(N'dbo.REF_CONTACTTYPE', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'REF_CONTACTTYPE; ';
IF OBJECT_ID(N'dbo.REF_ROLETYPE', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'REF_ROLETYPE; ';
IF OBJECT_ID(N'dbo.REF_ADDRESSROLE', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'REF_ADDRESSROLE; ';
IF OBJECT_ID(N'dbo.UPR', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UPR; ';
IF OBJECT_ID(N'dbo.ADDRESS', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'ADDRESS; ';
IF OBJECT_ID(N'dbo.COMPLEX', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'COMPLEX; ';
IF OBJECT_ID(N'dbo.PROPERTY', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'PROPERTY; ';
IF OBJECT_ID(N'dbo.CONDO', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'CONDO; ';
IF OBJECT_ID(N'dbo.BUILDING', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'BUILDING; ';
IF OBJECT_ID(N'dbo.UNIT', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UNIT; ';
IF OBJECT_ID(N'dbo.UPR_ADDRESS', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UPR_ADDRESS; ';
IF OBJECT_ID(N'dbo.EXTERNAL_IDENTIFIER_XREF', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'EXTERNAL_IDENTIFIER_XREF; ';
IF OBJECT_ID(N'dbo.CONTACT', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'CONTACT; ';
IF OBJECT_ID(N'dbo.UPR_CONTACT', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UPR_CONTACT; ';
IF OBJECT_ID(N'dbo.UPR_CLOSURE', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UPR_CLOSURE; ';
IF OBJECT_ID(N'dbo.AuditLog', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'AuditLog; ';
IF OBJECT_ID(N'dbo.UPRMATCHREVIEW_Q', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UPRMATCHREVIEW_Q; ';
IF OBJECT_ID(N'dbo.UPRSTATUSHISTORY', N'U') IS NULL SET @PreflightErrors = @PreflightErrors + N'UPRSTATUSHISTORY; ';

IF OBJECT_ID(N'dbo.fn_UPR_NormalizeSDATAccount', N'FN') IS NULL
   AND OBJECT_ID(N'dbo.fn_UPR_NormalizeSDATAccount', N'FS') IS NULL
    SET @PreflightErrors = @PreflightErrors + N'fn_UPR_NormalizeSDATAccount; ';
IF OBJECT_ID(N'dbo.fn_UPR_NormalizeStreetNumber', N'FN') IS NULL
    SET @PreflightErrors = @PreflightErrors + N'fn_UPR_NormalizeStreetNumber; ';
IF OBJECT_ID(N'dbo.fn_UPR_NormalizeZipCode', N'FN') IS NULL
    SET @PreflightErrors = @PreflightErrors + N'fn_UPR_NormalizeZipCode; ';
IF OBJECT_ID(N'dbo.fn_UPR_IsValidStreetNumber', N'FN') IS NULL
    SET @PreflightErrors = @PreflightErrors + N'fn_UPR_IsValidStreetNumber; ';
IF OBJECT_ID(N'dbo.fn_UPR_IsValidZipCode', N'FN') IS NULL
    SET @PreflightErrors = @PreflightErrors + N'fn_UPR_IsValidZipCode; ';
IF OBJECT_ID(N'dbo.fn_UPR_StdStreetToken', N'FN') IS NULL
    SET @PreflightErrors = @PreflightErrors + N'fn_UPR_StdStreetToken; ';

IF NULLIF(LTRIM(RTRIM(@PreflightErrors)), N'') IS NOT NULL
BEGIN
    SET @ErrorMessage = N'Preflight failed - missing objects: ' + @PreflightErrors;
    THROW 50001, @ErrorMessage, 1;
END;

BEGIN TRANSACTION;
/* Create the batch-summary dictionary entry using the client's actual defaults.
   Hold the small dictionary exclusively through this transaction so manual INT
   key allocation and the name check cannot race with another writer. Never
   renumber existing entities or change dictionary columns/defaults. */
IF OBJECT_ID('tempdb..#AuditEntityMap') IS NOT NULL DROP TABLE #AuditEntityMap;
CREATE TABLE #AuditEntityMap(EntityName SYSNAME NOT NULL PRIMARY KEY,EntityID INT NULL);
INSERT #AuditEntityMap(EntityName) VALUES
    (N'UPR_HIER_LOAD'),
    (N'REF_ENTITYTYPE'),
    (N'REF_PROPERTYTYPE'),
    (N'REF_ROLETYPE'),
    (N'REF_ADDRESSROLE'),
    (N'REF_CONTACTTYPE'),
    (N'UPR'),
    (N'ADDRESS'),
    (N'COMPLEX'),
    (N'PROPERTY'),
    (N'CONDO'),
    (N'BUILDING'),
    (N'UNIT'),
    (N'CONTACT'),
    (N'UPR_ADDRESS'),
    (N'UPR_CONTACT'),
    (N'EXTERNAL_IDENTIFIER_XREF'),
    (N'UPR_CLOSURE'),
    (N'UPRMATCHREVIEW_Q'),
    (N'UPRSTATUSHISTORY');
DECLARE @DictionaryRequired TABLE(ColumnName SYSNAME PRIMARY KEY,TypeID INT);
DECLARE @AuditEntityName SYSNAME,@AuditEntityDescription VARCHAR(250),@ResolvedAuditEntityID INT;
DECLARE AuditEntityNames CURSOR LOCAL FAST_FORWARD FOR SELECT EntityName FROM #AuditEntityMap ORDER BY EntityName;
OPEN AuditEntityNames;
FETCH NEXT FROM AuditEntityNames INTO @AuditEntityName;
WHILE @@FETCH_STATUS=0
BEGIN
    PRINT N'Resolving audit entity: '+@AuditEntityName;
    SET @ResolvedAuditEntityID=NULL;
    SET @AuditEntityDescription=CASE WHEN @AuditEntityName=N'UPR_HIER_LOAD'
        THEN 'Load batch summary; EntityRecordID 0' ELSE 'Loader row changes; readable before and after values' END;
DECLARE @SummaryMappingRows INT;
SELECT @SummaryMappingRows=COUNT(*)
FROM dbo.REF_ENTITY_IDENTIFICATION WITH(TABLOCKX,HOLDLOCK)
WHERE EntityName=@AuditEntityName;
IF @SummaryMappingRows>1
    THROW 50004,'Audit entity has duplicate entity dictionary names. Resolve the mapping before loading.',1;
IF NOT EXISTS(SELECT 1 FROM sys.columns
    WHERE object_id=OBJECT_ID(N'dbo.REF_ENTITY_IDENTIFICATION') AND name=N'EntityID' AND system_type_id=56)
    THROW 50004,'Audit entity dictionary EntityID must be INT. Return its actual layout before loading.',1;
DECLARE @ManualDictionaryID BIT=CASE WHEN EXISTS(SELECT 1 FROM sys.columns
    WHERE object_id=OBJECT_ID(N'dbo.REF_ENTITY_IDENTIFICATION') AND name=N'EntityID'
      AND is_identity=0 AND is_computed=0 AND default_object_id=0) THEN 1 ELSE 0 END;
DECLARE @NextEntityID INT=NULL;
DECLARE @LargestEntityID BIGINT;
/* A nullable manual key still needs a value: AuditLog.EntityNameID is NOT NULL.
   Repair only this loader's single NULL mapping; never renumber a non-NULL ID. */
IF @ManualDictionaryID=1 AND (@SummaryMappingRows=0 OR EXISTS(
    SELECT 1 FROM dbo.REF_ENTITY_IDENTIFICATION WHERE EntityName=@AuditEntityName AND EntityID IS NULL))
BEGIN
    SELECT @LargestEntityID=MAX(CONVERT(BIGINT,EntityID))
    FROM dbo.REF_ENTITY_IDENTIFICATION WITH(TABLOCKX,HOLDLOCK);
    IF @LargestEntityID>=2147483647
        THROW 50004,'Entity dictionary has no higher available INT ID. Existing IDs were preserved.',1;
    SET @NextEntityID=CONVERT(INT,CASE WHEN ISNULL(@LargestEntityID,0)<1 THEN 1 ELSE @LargestEntityID+1 END);
    IF @SummaryMappingRows=1
    BEGIN
        /* Dynamic: a static UPDATE of an IDENTITY EntityID fails compilation
           (Msg 8102) for the whole batch even though this branch never runs. */
        EXEC sys.sp_executesql N'UPDATE dbo.REF_ENTITY_IDENTIFICATION SET EntityID=@NextEntityID
        WHERE EntityName=@AuditEntityName AND EntityID IS NULL;',
            N'@NextEntityID INT,@AuditEntityName SYSNAME',@NextEntityID,@AuditEntityName;
        PRINT N'Repaired NULL EntityID on the single Audit entity mapping; existing non-NULL IDs were preserved.';
    END;
END;
IF @SummaryMappingRows=0
BEGIN
    DELETE FROM @DictionaryRequired;
    INSERT @DictionaryRequired(ColumnName,TypeID)
    SELECT name,system_type_id FROM sys.columns
    WHERE object_id=OBJECT_ID(N'dbo.REF_ENTITY_IDENTIFICATION')
      AND name<>N'EntityName' AND (is_nullable=0 OR name=N'EntityID') AND is_identity=0 AND is_computed=0
      AND default_object_id=0 AND system_type_id<>189;
    /* Required metadata columns the loader can fill, in both the earlier and the
       November 2026 record layout names. */
    DECLARE @DictionaryValueMap TABLE(ColumnName SYSNAME PRIMARY KEY,ParameterName SYSNAME NOT NULL);
    /* Runs once per audit entity; a table variable keeps rows across loop passes. */
    DELETE FROM @DictionaryValueMap;
    INSERT @DictionaryValueMap(ColumnName,ParameterName) VALUES
        (N'EntityDescription',N'@description'),
        (N'IsActive',N'@active'),(N'ActiveInd',N'@active'),(N'DeletedInd',N'@deleted'),(N'DeleteInd',N'@deleted'),
        (N'CreatedDate',N'@created'),(N'CreationDate',N'@created'),(N'LastUpdateDate',N'@created'),
        (N'CreatedBy',N'@creator'),(N'CreationUserID',N'@creator'),(N'LastUpdateUserID',N'@creator');
    IF EXISTS(SELECT 1 FROM @DictionaryRequired r
        WHERE r.ColumnName<>N'EntityID' AND NOT EXISTS(SELECT 1 FROM @DictionaryValueMap m WHERE m.ColumnName=r.ColumnName))
    BEGIN
        SELECT r.ColumnName AS UnmappedRequiredDictionaryColumn,TYPE_NAME(r.TypeID) AS DataType
        FROM @DictionaryRequired r
        WHERE r.ColumnName<>N'EntityID' AND NOT EXISTS(SELECT 1 FROM @DictionaryValueMap m WHERE m.ColumnName=r.ColumnName);
        THROW 50004,'Entity dictionary has unfamiliar required fields. See UnmappedRequiredDictionaryColumn results; no dictionary row was inserted.',1;
    END;
    DECLARE @DictionaryInsertColumns NVARCHAR(MAX)=N'[EntityName]';
    DECLARE @DictionaryInsertValues NVARCHAR(MAX)=N'@name';
    IF @ManualDictionaryID=1
    BEGIN
        SET @DictionaryInsertColumns+=N',[EntityID]';
        SET @DictionaryInsertValues+=N',@id';
    END;
    /* One assignment per row keeps each column paired with its value. */
    SELECT @DictionaryInsertColumns+=N','+QUOTENAME(m.ColumnName),
           @DictionaryInsertValues+=N','+m.ParameterName
    FROM @DictionaryRequired r INNER JOIN @DictionaryValueMap m ON m.ColumnName=r.ColumnName;
    DECLARE @DictionaryInsertSql NVARCHAR(MAX)=N'INSERT INTO dbo.REF_ENTITY_IDENTIFICATION ('
        +@DictionaryInsertColumns+N') VALUES ('+@DictionaryInsertValues+N');';
    EXEC sys.sp_executesql @DictionaryInsertSql,
        N'@name VARCHAR(100),@id INT,@description VARCHAR(250),@active BIT,@deleted BIT,@created DATETIME2(0),@creator NVARCHAR(100)',
        @name=@AuditEntityName,@id=@NextEntityID,@description=@AuditEntityDescription,
        @active=1,@deleted=0,@created=@Now,@creator=@AuditUser;
    PRINT N'Created the Audit entity dictionary entry; existing entity IDs were preserved.';
END;
IF (SELECT COUNT(*) FROM dbo.REF_ENTITY_IDENTIFICATION WHERE EntityName=@AuditEntityName)<>1
    THROW 50004,'Audit entity must have one unambiguous entity dictionary mapping.',1;
SELECT @ResolvedAuditEntityID=EntityID FROM dbo.REF_ENTITY_IDENTIFICATION WHERE EntityName=@AuditEntityName;
IF @ResolvedAuditEntityID IS NULL
    THROW 50004,'Audit entity EntityID is NULL after dictionary resolution. Check its default/computed definition and triggers; business loading has not started.',1;
IF (SELECT COUNT(*) FROM dbo.REF_ENTITY_IDENTIFICATION WHERE EntityID=@ResolvedAuditEntityID)<>1
    THROW 50004,'Audit entity EntityID is shared by multiple dictionary rows. Resolve the mapping before loading.',1;
PRINT N'Audit mapping verified: ' + @AuditEntityName + N' EntityID=' + CONVERT(NVARCHAR(20),@ResolvedAuditEntityID);

    UPDATE #AuditEntityMap SET EntityID=@ResolvedAuditEntityID WHERE EntityName=@AuditEntityName;
    FETCH NEXT FROM AuditEntityNames INTO @AuditEntityName;
END;
CLOSE AuditEntityNames;
DEALLOCATE AuditEntityNames;
SELECT @SummaryEntityID=EntityID FROM #AuditEntityMap WHERE EntityName=N'UPR_HIER_LOAD';
PRINT N'Loader audit mode: row changes and batch summary are written directly to the existing AuditLog as readable text.';
/* Reject existing duplicate pairs before loading business rows. Hold these locks
   through the transaction. Ensure pair uniqueness and both index directions now,
   before loading business rows; Step 12 later synchronizes pair distances. Individual ancestor/descendant IDs are not unique.
   A later load failure rolls back the transaction, including newly added indexes. */
DECLARE @ClosureObjectID INT=OBJECT_ID(N'dbo.UPR_CLOSURE');
IF EXISTS(SELECT 1 FROM dbo.UPR_CLOSURE WITH(UPDLOCK,HOLDLOCK)
          GROUP BY AncestorUPRID,DescendantUPRID HAVING COUNT_BIG(*)>1)
BEGIN
    SELECT TOP(20) AncestorUPRID,DescendantUPRID,COUNT_BIG(*) AS DuplicateRows
    FROM dbo.UPR_CLOSURE GROUP BY AncestorUPRID,DescendantUPRID
    HAVING COUNT_BIG(*)>1 ORDER BY AncestorUPRID,DescendantUPRID;
    THROW 50006,'UPR_CLOSURE contains duplicate ancestor/descendant pairs. Load stopped; review the reported duplicates before rerunning.',1;
END;

/* CLOSURE_INDEX_SETUP_BEGIN
   R10: ensure indexes before business loading. Match definitions, not names.
   Keep existing indexes/constraints intact; choose an unused name if needed.
   The enclosing load transaction also rolls back newly created indexes on failure. */
/* CLOSURE_FORWARD_INDEX_CHECK */
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes i
    JOIN sys.index_columns a ON a.object_id=i.object_id AND a.index_id=i.index_id AND a.key_ordinal=1
    JOIN sys.columns ac ON ac.object_id=a.object_id AND ac.column_id=a.column_id
    JOIN sys.index_columns d ON d.object_id=i.object_id AND d.index_id=i.index_id AND d.key_ordinal=2
    JOIN sys.columns dc ON dc.object_id=d.object_id AND dc.column_id=d.column_id
    WHERE i.object_id=@ClosureObjectID AND i.[type] IN (1,2)
      AND i.is_unique=1 AND i.ignore_dup_key=0 AND i.is_disabled=0
      AND i.has_filter=0 AND i.is_hypothetical=0
      AND ac.name=N'AncestorUPRID' AND dc.name=N'DescendantUPRID'
      AND (SELECT COUNT(*) FROM sys.index_columns k
           WHERE k.object_id=i.object_id AND k.index_id=i.index_id AND k.key_ordinal>0)=2
)
BEGIN
    DECLARE @ClosureForwardIndexName SYSNAME=N'UX_UPR_CLOSURE_AncestorDescendant';
    DECLARE @ClosureForwardIndexSuffix INT=0;
    WHILE EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=@ClosureObjectID AND name=@ClosureForwardIndexName)
    BEGIN
        SET @ClosureForwardIndexSuffix=@ClosureForwardIndexSuffix+1;
        SET @ClosureForwardIndexName=N'UX_UPR_CLOSURE_AncestorDescendant_Loader'+CONVERT(NVARCHAR(10),@ClosureForwardIndexSuffix);
    END;
    DECLARE @ClosureForwardIndexSql NVARCHAR(MAX)=N'CREATE UNIQUE NONCLUSTERED INDEX '
        +QUOTENAME(@ClosureForwardIndexName)
        +N' ON dbo.UPR_CLOSURE(AncestorUPRID,DescendantUPRID) INCLUDE([Level]);';
    EXEC sys.sp_executesql @ClosureForwardIndexSql;
    PRINT N'Created closure index '+QUOTENAME(@ClosureForwardIndexName)+N'; existing indexes preserved.';
END;

/* Descendant-first seeks need DescendantUPRID as the leading key; AncestorUPRID
   may be any later key or an included column. R13 accepts the client layout's
   IX_UPR_CLOSURE_Descendant (DescendantUPRID, Level, AncestorUPRID) as is. */
/* CLOSURE_REVERSE_INDEX_CHECK */
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes i
    JOIN sys.index_columns d ON d.object_id=i.object_id AND d.index_id=i.index_id AND d.key_ordinal=1
    JOIN sys.columns dc ON dc.object_id=d.object_id AND dc.column_id=d.column_id
    JOIN sys.index_columns a ON a.object_id=i.object_id AND a.index_id=i.index_id
        AND (a.key_ordinal>1 OR a.is_included_column=1)
    JOIN sys.columns ac ON ac.object_id=a.object_id AND ac.column_id=a.column_id
    WHERE i.object_id=@ClosureObjectID AND i.[type] IN (1,2)
      AND i.is_disabled=0 AND i.has_filter=0 AND i.is_hypothetical=0
      AND dc.name=N'DescendantUPRID' AND ac.name=N'AncestorUPRID'
)
BEGIN
    DECLARE @ClosureReverseIndexName SYSNAME=N'IX_UPR_CLOSURE_Descendant';
    DECLARE @ClosureReverseIndexSuffix INT=0;
    WHILE EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=@ClosureObjectID AND name=@ClosureReverseIndexName)
    BEGIN
        SET @ClosureReverseIndexSuffix=@ClosureReverseIndexSuffix+1;
        SET @ClosureReverseIndexName=N'IX_UPR_CLOSURE_Descendant_Loader'+CONVERT(NVARCHAR(10),@ClosureReverseIndexSuffix);
    END;
    DECLARE @ClosureReverseIndexSql NVARCHAR(MAX)=N'CREATE NONCLUSTERED INDEX '
        +QUOTENAME(@ClosureReverseIndexName)
        +N' ON dbo.UPR_CLOSURE(DescendantUPRID,AncestorUPRID) INCLUDE([Level]);';
    EXEC sys.sp_executesql @ClosureReverseIndexSql;
    PRINT N'Created closure index '+QUOTENAME(@ClosureReverseIndexName)+N'; existing indexes preserved.';
END;
PRINT N'Closure indexes verified: unique ancestor/descendant pair and descendant-first traversal.';
/* CLOSURE_INDEX_SETUP_END */

PRINT N'Step 0 complete - required tables/functions present.';

/* ============================================================================
   1. SEED / ENSURE REF codes used by load
   ============================================================================ */
/* Statement OUTPUT captures changes without assuming audit triggers exist.
   Values are readable labeled text; the closure pair is retained in both images. */
IF OBJECT_ID('tempdb..#AuditEvents') IS NOT NULL DROP TABLE #AuditEvents;
CREATE TABLE #AuditEvents(
    EventID BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    EntityName SYSNAME NOT NULL,UPRID BIGINT NULL,EntityRecordID BIGINT NOT NULL,
    OperationType VARCHAR(20) NOT NULL,OldValues NVARCHAR(MAX) NULL,NewValue NVARCHAR(MAX) NULL
);
DECLARE @AuditDmlRows INT=0;
PRINT N'Step 1: Ensure REF entity / role / address / contact / property types...';

IF NOT EXISTS (SELECT 1 FROM dbo.REF_ENTITYTYPE WHERE Description = N'Complex')
    INSERT INTO dbo.REF_ENTITYTYPE (Description, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ENTITYTYPE',CAST(NULL AS BIGINT),inserted.[EntityTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'Complex', @NowUtc, @AuditUser, @AuditUser, @NowUtc);
IF NOT EXISTS (SELECT 1 FROM dbo.REF_ENTITYTYPE WHERE Description = N'Property')
    INSERT INTO dbo.REF_ENTITYTYPE (Description, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ENTITYTYPE',CAST(NULL AS BIGINT),inserted.[EntityTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'Property', @NowUtc, @AuditUser, @AuditUser, @NowUtc);
IF NOT EXISTS (SELECT 1 FROM dbo.REF_ENTITYTYPE WHERE Description = N'Building')
    INSERT INTO dbo.REF_ENTITYTYPE (Description, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ENTITYTYPE',CAST(NULL AS BIGINT),inserted.[EntityTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'Building', @NowUtc, @AuditUser, @AuditUser, @NowUtc);
IF NOT EXISTS (SELECT 1 FROM dbo.REF_ENTITYTYPE WHERE Description = N'Unit')
    INSERT INTO dbo.REF_ENTITYTYPE (Description, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ENTITYTYPE',CAST(NULL AS BIGINT),inserted.[EntityTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'Unit', @NowUtc, @AuditUser, @AuditUser, @NowUtc);
IF NOT EXISTS (SELECT 1 FROM dbo.REF_ENTITYTYPE WHERE Description = N'Condo')
    INSERT INTO dbo.REF_ENTITYTYPE (Description, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ENTITYTYPE',CAST(NULL AS BIGINT),inserted.[EntityTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'Condo', @NowUtc, @AuditUser, @AuditUser, @NowUtc);
IF NOT EXISTS (SELECT 1 FROM dbo.REF_ENTITYTYPE WHERE Description = N'ADU')
    INSERT INTO dbo.REF_ENTITYTYPE (Description, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ENTITYTYPE',CAST(NULL AS BIGINT),inserted.[EntityTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'ADU', @NowUtc, @AuditUser, @AuditUser, @NowUtc);

IF NOT EXISTS (SELECT 1 FROM dbo.REF_ROLETYPE WHERE RoleTypeCode = N'OWNER')
    INSERT INTO dbo.REF_ROLETYPE (RoleTypeCode, Description, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ROLETYPE',CAST(NULL AS BIGINT),inserted.[RoleTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'RoleTypeID = ' + CASE WHEN inserted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeCode = ' + CASE WHEN inserted.[RoleTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[RoleTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'OWNER', N'Owner', @AuditUser, @NowUtc, @AuditUser, @NowUtc);

IF NOT EXISTS (SELECT 1 FROM dbo.REF_ADDRESSROLE WHERE AddressRoleCode = N'PHYSICAL')
    INSERT INTO dbo.REF_ADDRESSROLE (AddressRoleCode, Description, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_ADDRESSROLE',CAST(NULL AS BIGINT),inserted.[AddressRoleID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleCode = ' + CASE WHEN inserted.[AddressRoleCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'PHYSICAL', N'Physical Address', @AuditUser, @NowUtc, @AuditUser, @NowUtc);

IF NOT EXISTS (SELECT 1 FROM dbo.REF_CONTACTTYPE WHERE ContactTypeCode = N'ORGANIZATION')
    INSERT INTO dbo.REF_CONTACTTYPE (ContactTypeCode, Description, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)
OUTPUT N'REF_CONTACTTYPE',CAST(NULL AS BIGINT),inserted.[ContactTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'ContactTypeID = ' + CASE WHEN inserted.[ContactTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactTypeCode = ' + CASE WHEN inserted.[ContactTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Description = ' + CASE WHEN inserted.[Description] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Description],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeleteInd = ' + CASE WHEN inserted.[DeleteInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeleteInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ActiveInd = ' + CASE WHEN inserted.[ActiveInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ActiveInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
VALUES (N'ORGANIZATION', N'Organization', @AuditUser, @NowUtc, @AuditUser, @NowUtc);

/* Ensure core property-type short codes (incl. INSTCF used by MA mapping) */
IF OBJECT_ID('tempdb..#SeedPT') IS NOT NULL DROP TABLE #SeedPT;
CREATE TABLE #SeedPT (
    Code NVARCHAR(128) NOT NULL PRIMARY KEY,
    Name NVARCHAR(128) NOT NULL,
    AllowBldg BIT NOT NULL,
    AllowUnit BIT NOT NULL
);
INSERT INTO #SeedPT (Code, Name, AllowBldg, AllowUnit) VALUES
    (N'SF',     N'Single Family', 1, 1),
    (N'MULTI',  N'Multi-Family', 1, 1),
    (N'TH',     N'Townhouse', 1, 1),
    (N'CONDO',  N'Condominium', 1, 1),
    (N'MIXED',  N'Mixed Use', 1, 1),
    (N'LAND',   N'Vacant Land', 1, 0),
    (N'WAREHS', N'Warehouse', 1, 0),
    (N'OFFICE', N'Office', 1, 0),
    (N'PARK',   N'Park', 1, 0),
    (N'APT',    N'Apartment Complex', 1, 1),
    (N'INSTCF', N'Institutional/Community Facilities', 1, 0),
    (N'UNKNWN', N'Unknown / not supplied by source', 1, 1);

INSERT INTO dbo.REF_PROPERTYTYPE
    (PropertyTypeCode, PropertyTypeName, AllowsBuildings, AllowsUnits, DeletedInd,
     CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'REF_PROPERTYTYPE',CAST(NULL AS BIGINT),inserted.[PropertyTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'PropertyTypeID = ' + CASE WHEN inserted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN inserted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeName = ' + CASE WHEN inserted.[PropertyTypeName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AllowsBuildings = ' + CASE WHEN inserted.[AllowsBuildings] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AllowsBuildings],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AllowsUnits = ' + CASE WHEN inserted.[AllowsUnits] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AllowsUnits],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    s.Code, s.Name, s.AllowBldg, s.AllowUnit, 0,
    @AuditUser, @Now, @AuditUser, @Now
FROM #SeedPT s
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.REF_PROPERTYTYPE t WHERE t.PropertyTypeCode = s.Code
);

SELECT @EtComplex  = EntityTypeID FROM dbo.REF_ENTITYTYPE WHERE Description = N'Complex';
SELECT @EtProperty = EntityTypeID FROM dbo.REF_ENTITYTYPE WHERE Description = N'Property';
SELECT @EtBuilding = EntityTypeID FROM dbo.REF_ENTITYTYPE WHERE Description = N'Building';
SELECT @EtUnit     = EntityTypeID FROM dbo.REF_ENTITYTYPE WHERE Description = N'Unit';
SELECT @EtCondo    = EntityTypeID FROM dbo.REF_ENTITYTYPE WHERE Description = N'Condo';
SELECT @RoleOwner  = RoleTypeID FROM dbo.REF_ROLETYPE WHERE RoleTypeCode = N'OWNER';
SELECT @AddrPhysical = AddressRoleID FROM dbo.REF_ADDRESSROLE WHERE AddressRoleCode = N'PHYSICAL';
SELECT @CtOrg = ContactTypeID FROM dbo.REF_CONTACTTYPE WHERE ContactTypeCode = N'ORGANIZATION';

IF @EtComplex IS NULL OR @EtProperty IS NULL OR @EtBuilding IS NULL OR @EtUnit IS NULL OR @EtCondo IS NULL
    THROW 50002, N'REF_ENTITYTYPE missing Complex/Property/Building/Unit/Condo.', 1;
IF @RoleOwner IS NULL OR @AddrPhysical IS NULL OR @CtOrg IS NULL
    THROW 50003, N'REF OWNER / PHYSICAL / ORGANIZATION missing.', 1;

PRINT N'Step 1 complete.';

/* CONDO_UNIT_REPAIR_BEGIN
   A Unit's Building is its ParentUPRID. Since the November 2026 layout removed
   UNIT.BuildingID, nothing identifies the correct Building for a Unit attached
   directly to a Condo, so such links are reported and the load stops; none are
   guessed. (R9-R12 repaired them from UNIT.BuildingID.) */
IF OBJECT_ID('tempdb..#CondoUnitParentRepair') IS NOT NULL DROP TABLE #CondoUnitParentRepair;
/* CONDO_UNIT_CANDIDATES_BEGIN */
SELECT u.UPRID AS UnitUPRID,u.ParentUPRID AS CondoUPRID,
    Issue=N'Unit is attached directly to a Condo; attach it to its Building before loading'
INTO #CondoUnitParentRepair
FROM dbo.UPR u JOIN dbo.UPR co ON co.UPRID=u.ParentUPRID AND co.EntityTypeID=@EtCondo
WHERE u.EntityTypeID=@EtUnit;
/* CONDO_UNIT_CANDIDATES_END */
IF EXISTS(SELECT 1 FROM #CondoUnitParentRepair)
BEGIN
    SELECT UnitUPRID,CondoUPRID,Issue FROM #CondoUnitParentRepair ORDER BY UnitUPRID;
    THROW 50008,'Units are attached directly to a Condo and UNIT has no BuildingID to repair them. Review the UnitUPRID/CondoUPRID grid; the transaction is rolled back.',1;
END;
DECLARE @CondoUnitsReparented INT=0;
/* CONDO_UNIT_REPAIR_END */

/* ============================================================================
   2. READ MA -> #MA
   ============================================================================ */
PRINT N'Step 2: Read MasterAddress (MAIncomingTableX1)...';

IF OBJECT_ID(N'dbo.MAIncomingTableX1', N'U') IS NULL
    THROW 50010, N'MA source table dbo.MAIncomingTableX1 not found.', 1;

IF OBJECT_ID('tempdb..#MA') IS NOT NULL DROP TABLE #MA;

BEGIN TRY
    SELECT
        ma.MasterAddressID,
        SourceSystem         = CONVERT(VARCHAR(50), N'ADDRESS_MASTER'),
        SourceRecordID       = CONVERT(VARCHAR(150), ma.MasterAddressID),
        MasterAddressID_Out  = ma.MasterAddressID,
        KdatRecordID         = CAST(NULL AS INT),
        AccountNumber        = dbo.fn_UPR_NormalizeSDATAccount(
            NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), ma.Account))), N'')),
        ParcelID             = NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), ma.ParcelNumber))), N''),
        StreetNumber         = NULLIF(dbo.fn_UPR_NormalizeStreetNumber(CONVERT(NVARCHAR(20), ma.StreetNumber)), N''),
        StreetName           = NULLIF(UPPER(LTRIM(RTRIM(ma.StreetName))), N''),
        StreetType           = CASE UPPER(LTRIM(RTRIM(ma.StreetType)))
            WHEN N'STREET' THEN N'ST'  WHEN N'ST' THEN N'ST'
            WHEN N'AVENUE' THEN N'AVE' WHEN N'AVE' THEN N'AVE'
            WHEN N'ROAD'   THEN N'RD'  WHEN N'RD'  THEN N'RD'
            WHEN N'LANE'   THEN N'LN'  WHEN N'LN'  THEN N'LN'
            WHEN N'COURT'  THEN N'CT'  WHEN N'CT'  THEN N'CT'
            WHEN N'DRIVE'  THEN N'DR'  WHEN N'DR'  THEN N'DR'
            WHEN N'BOULEVARD' THEN N'BLVD' WHEN N'BLVD' THEN N'BLVD' WHEN N'BLV' THEN N'BLVD'
            WHEN N'PLACE'  THEN N'PL'  WHEN N'PL'  THEN N'PL'
            WHEN N'WAY' THEN N'WAY' WHEN N'CIRCLE' THEN N'CIR' WHEN N'CIR' THEN N'CIR'
            WHEN N'TERRACE' THEN N'TER' WHEN N'TER' THEN N'TER'
            WHEN N'PARKWAY' THEN N'PKWY' WHEN N'PKWY' THEN N'PKWY'
            WHEN N'HIGHWAY' THEN N'HWY' WHEN N'HWY' THEN N'HWY'
            WHEN N'TRAIL' THEN N'TRL' WHEN N'TRL' THEN N'TRL'
            WHEN N'SQUARE' THEN N'SQ' WHEN N'SQ' THEN N'SQ'
            ELSE NULLIF(UPPER(LTRIM(RTRIM(ma.StreetType))), N'')
        END,
        UnitNumber           = NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), ma.Unit))), N''),
        CondoUnit            = CAST(NULL AS NVARCHAR(50)),
        City                 = NULLIF(UPPER(LTRIM(RTRIM(ma.City))), N''),
        [State]              = CAST(NULL AS CHAR(2)),
        ZipCode              = dbo.fn_UPR_NormalizeZipCode(ma.ZipCode),
        PropertyTypeRaw      = NULLIF(UPPER(LTRIM(RTRIM(ma.LUCategory))), N''),
        PropertyType         = CONVERT(NVARCHAR(6), CASE
            WHEN NULLIF(LTRIM(RTRIM(ma.LUCategory)), N'') IS NULL THEN NULL
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%MULT%FAMILY%' THEN N'MULTI'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%MULTIFAMILY%' THEN N'MULTI'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%MULTY%FAMILY%' THEN N'MULTI'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) IN (N'MULTI', N'MULTY', N'MULTI-FAMILY', N'MULTY-FAMILY') THEN N'MULTI'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%APART%' THEN N'APT'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) IN (N'APT', N'APARTMENT', N'APARTMENTS') THEN N'APT'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%CONDO%' THEN N'CONDO'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) IN (N'C') THEN N'CONDO'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'SINGLE FAMILY DETACHED' THEN N'SF'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'SINGLE FAMILY ATTACHED' THEN N'SF'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'VACANT' THEN N'LAND'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%VACANT%' THEN N'LAND'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'TOWNHOUSE' THEN N'TH'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'MIXED USE' THEN N'MIXED'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'OFFICE' THEN N'OFFICE'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%OFFICE%' THEN N'OFFICE'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%WAREHOUSE%' THEN N'WAREHS'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) = N'PARK' THEN N'PARK'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%PARK%'
             AND UPPER(LTRIM(RTRIM(ma.LUCategory))) NOT LIKE N'%PARKWAY%' THEN N'PARK'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'%INSTITUTIONAL%COMMUNITY%' THEN N'INSTCF'
            WHEN UPPER(LTRIM(RTRIM(ma.LUCategory))) LIKE N'INSTITUTIONAL/%' THEN N'INSTCF'
            ELSE LEFT(
                REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(
                    UPPER(LTRIM(RTRIM(ma.LUCategory))),
                    N'/', N''), N' ', N''), N'-', N''), N'&', N''), N'''', N''),
                6)
        END),
        OwnerName            = CAST(NULL AS NVARCHAR(200)),
        YearBuilt            = CAST(NULL AS SMALLINT),
        DwellingUnits        = CAST(NULL AS INT),
        YCoordinate          = TRY_CONVERT(INT, NULLIF(ma.YCoordinate, 0)),
        XCoordinate          = TRY_CONVERT(INT, NULLIF(ma.XCoordinate, 0)),
        NormalizedStreetAddress = UPPER(LTRIM(RTRIM(
            ISNULL(dbo.fn_UPR_NormalizeStreetNumber(CONVERT(NVARCHAR(20), ma.StreetNumber)), N'') + N' ' +
            ISNULL(UPPER(LTRIM(RTRIM(ma.StreetName))), N'') + N' ' +
            COALESCE(dbo.fn_UPR_StdStreetToken(CONVERT(NVARCHAR(50), ma.StreetType)),
                   NULLIF(UPPER(LTRIM(RTRIM(ma.StreetType))), N''), N'')
        ))),
        NormalizedFullAddress = UPPER(LTRIM(RTRIM(
            ISNULL(dbo.fn_UPR_NormalizeStreetNumber(CONVERT(NVARCHAR(20), ma.StreetNumber)), N'') + N' ' +
            ISNULL(UPPER(LTRIM(RTRIM(ma.StreetName))), N'') + N' ' +
            COALESCE(dbo.fn_UPR_StdStreetToken(CONVERT(NVARCHAR(50), ma.StreetType)),
                   NULLIF(UPPER(LTRIM(RTRIM(ma.StreetType))), N''), N'') + N' ' +
            ISNULL(UPPER(LTRIM(RTRIM(ma.City))), N'') + N' ' +
            ISNULL(LEFT(REPLACE(dbo.fn_UPR_NormalizeZipCode(ma.ZipCode), N'-', N''), 5), N'')
        ))),
        HasRequiredAddress   = CASE
            WHEN NULLIF(UPPER(LTRIM(RTRIM(ma.StreetName))), N'') IS NULL THEN 0
            WHEN dbo.fn_UPR_IsValidStreetNumber(ma.BaseStreetNumber) = 0 THEN 0
            ELSE 1
        END
    INTO #MA
    /* R15: source text cleaned once: blank or the text 'NULL' (an exported NULL)
       is no value. Written inline (no function, no REPLACE on NVARCHAR(MAX)) so
       777k rows stay cheap. The MA StreetSuffix is part of the street number
       (822-H), as in MA FullAddress. */
    FROM (
        SELECT src.MasterAddressID,
            Account          = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.Account))), N''), N'NULL'),
            ParcelNumber     = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.ParcelNumber))), N''), N'NULL'),
            BaseStreetNumber = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.StreetNumber))), N''), N'NULL'),
            StreetNumber     = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.StreetNumber))), N''), N'NULL')
                /* R16: not for MultiFamily / Apartment / Condo land uses. Their street
                   number is the Building (C Number, one-address MultiFamily); SDAT has
                   no suffix column, so adding it there broke those matches in R15. */
                + CASE WHEN UPPER(CONVERT(NVARCHAR(200), src.LUCategory)) LIKE N'%MULT%FAMILY%'
                         OR UPPER(CONVERT(NVARCHAR(200), src.LUCategory)) LIKE N'%APART%'
                         OR UPPER(CONVERT(NVARCHAR(200), src.LUCategory)) LIKE N'%CONDO%'
                         OR UPPER(LTRIM(RTRIM(CONVERT(NVARCHAR(200), src.LUCategory))))
                            IN (N'MULTI', N'MULTY', N'MULTY-FAMILY', N'APT', N'C')
                    THEN N'' ELSE ISNULL(N'-' + UPPER(NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.StreetSuffix))), N''), N'NULL')), N'') END,
            StreetName       = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.StreetName))), N''), N'NULL'),
            StreetType       = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.StreetType))), N''), N'NULL'),
            Unit             = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.Unit))), N''), N'NULL'),
            City             = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.City))), N''), N'NULL'),
            ZipCode          = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.ZipCode))), N''), N'NULL'),
            LUCategory       = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.LUCategory))), N''), N'NULL'),
            src.XCoordinate, src.YCoordinate
        FROM dbo.MAIncomingTableX1 src
    ) ma;
END TRY
BEGIN CATCH
    SET @ErrorMessage = N'Cannot read MasterAddress source: ' + ERROR_MESSAGE()
        + N' - verify dbo.MAIncomingTableX1.';
    THROW 50010, @ErrorMessage, 1;
END CATCH;

SET @MARead = (SELECT COUNT(*) FROM #MA);
PRINT N'Step 2 complete - MA rows: ' + CONVERT(NVARCHAR(20), @MARead);

/* Seed any new MA-derived property type codes */
IF OBJECT_ID('tempdb..#MaPT') IS NOT NULL DROP TABLE #MaPT;
SELECT
    PropertyType AS Code,
    COALESCE(MAX(PropertyTypeRaw), PropertyType) AS TypeName
INTO #MaPT
FROM #MA
WHERE NULLIF(LTRIM(RTRIM(PropertyType)), N'') IS NOT NULL
GROUP BY PropertyType;

INSERT INTO dbo.REF_PROPERTYTYPE
    (PropertyTypeCode, PropertyTypeName, AllowsBuildings, AllowsUnits, DeletedInd,
     CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'REF_PROPERTYTYPE',CAST(NULL AS BIGINT),inserted.[PropertyTypeID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'PropertyTypeID = ' + CASE WHEN inserted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN inserted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeName = ' + CASE WHEN inserted.[PropertyTypeName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AllowsBuildings = ' + CASE WHEN inserted.[AllowsBuildings] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AllowsBuildings],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AllowsUnits = ' + CASE WHEN inserted.[AllowsUnits] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AllowsUnits],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    m.Code,
    LEFT(m.TypeName, 128),
    1,
    CASE WHEN m.Code IN (N'SF', N'LAND', N'OFFICE', N'WAREHS', N'PARK', N'INSTCF') THEN 0 ELSE 1 END,
    0, @AuditUser, @Now, @AuditUser, @Now
FROM #MaPT m
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.REF_PROPERTYTYPE t WHERE t.PropertyTypeCode = m.Code
);
DROP TABLE #MaPT;

/* ============================================================================
   3. READ SDAT -> #SDAT
   ============================================================================ */
PRINT N'Step 3: Read SDAT (SDATIncomingTableX1)...';

IF OBJECT_ID(N'dbo.SDATIncomingTableX1', N'U') IS NULL
    THROW 50011, N'SDAT source table dbo.SDATIncomingTableX1 not found.', 1;

IF COL_LENGTH(N'dbo.SDATIncomingTableX1', N'CondoUnit') IS NULL
    THROW 50012, N'SDATIncomingTableX1.CondoUnit missing. Run the whole script from the top (schema-ensure batch adds it).', 1;

IF OBJECT_ID('tempdb..#SDAT') IS NOT NULL DROP TABLE #SDAT;

BEGIN TRY
    SELECT
        KdatRecordID         = TRY_CONVERT(INT, s.RealPropertyTaxInformationID),
        SourceSystem         = CONVERT(VARCHAR(50), N'KDAT'),
        SourceRecordID       = CONVERT(VARCHAR(150), s.RealPropertyTaxInformationID),
        MasterAddressID_Out  = CAST(NULL AS INT),
        AccountNumber        = dbo.fn_UPR_NormalizeSDATAccount(
            NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), s.AccountNumber))), N'')),
        ParcelID             = NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), s.Parcel))), N''),
        StreetNumber         = NULLIF(dbo.fn_UPR_NormalizeStreetNumber(LTRIM(RTRIM(s.PremisesNumber))), N''),
        StreetName           = NULLIF(UPPER(LTRIM(RTRIM(s.PremisesStreetName))), N''),
        StreetType           = CASE UPPER(LTRIM(RTRIM(s.PremisesStreetType)))
            WHEN N'STREET' THEN N'ST'  WHEN N'ST' THEN N'ST'
            WHEN N'AVENUE' THEN N'AVE' WHEN N'AVE' THEN N'AVE'
            WHEN N'ROAD'   THEN N'RD'  WHEN N'RD'  THEN N'RD'
            WHEN N'LANE'   THEN N'LN'  WHEN N'LN'  THEN N'LN'
            WHEN N'COURT'  THEN N'CT'  WHEN N'CT'  THEN N'CT'
            WHEN N'DRIVE'  THEN N'DR'  WHEN N'DR'  THEN N'DR'
            WHEN N'BOULEVARD' THEN N'BLVD' WHEN N'BLVD' THEN N'BLVD' WHEN N'BLV' THEN N'BLVD'
            WHEN N'PLACE'  THEN N'PL'  WHEN N'PL'  THEN N'PL'
            WHEN N'WAY' THEN N'WAY' WHEN N'CIRCLE' THEN N'CIR' WHEN N'CIR' THEN N'CIR'
            WHEN N'TERRACE' THEN N'TER' WHEN N'TER' THEN N'TER'
            WHEN N'PARKWAY' THEN N'PKWY' WHEN N'PKWY' THEN N'PKWY'
            WHEN N'HIGHWAY' THEN N'HWY' WHEN N'HWY' THEN N'HWY'
            WHEN N'TRAIL' THEN N'TRL' WHEN N'TRL' THEN N'TRL'
            WHEN N'SQUARE' THEN N'SQ' WHEN N'SQ' THEN N'SQ'
            ELSE NULLIF(UPPER(LTRIM(RTRIM(s.PremisesStreetType))), N'')
        END,
        UnitNumber           = NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), s.CondoUnit))), N''),
        CondoUnit            = NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(50), s.CondoUnit))), N''),
        City                 = NULLIF(UPPER(LTRIM(RTRIM(s.PremisesCity))), N''),
        [State]              = CASE
            WHEN LEN(UPPER(LTRIM(RTRIM(ISNULL(s.PremisesState, N''))))) = 2
             AND UPPER(LTRIM(RTRIM(s.PremisesState))) NOT LIKE N'%[^A-Z]%'
                THEN UPPER(LTRIM(RTRIM(s.PremisesState)))
            ELSE NULL
        END,
        ZipCode              = dbo.fn_UPR_NormalizeZipCode(s.PremisesZipCode),
        PropertyTypeRaw      = CAST(NULL AS NVARCHAR(50)),
        /* SDAT has no land use. R16 (client rule): an SDAT row with a CondoUnit is a
           condo; without one it is a Property, flagged CondoUnitInd = 1.
           MA still decides accounts that MA also has. */
        PropertyType         = CONVERT(NVARCHAR(6), CASE
            WHEN s.CondoUnit IS NULL THEN NULL ELSE N'CONDO' END),
        OwnerName            = NULLIF(LTRIM(RTRIM(CAST(s.Owner AS NVARCHAR(200)))), N''),
        YearBuilt            = TRY_CONVERT(SMALLINT, s.YearBuilt),
        DwellingUnits        = TRY_CONVERT(INT, s.DwellingUnits),
        YCoordinate          = CAST(NULL AS INT),
        XCoordinate          = CAST(NULL AS INT),
        NormalizedStreetAddress = UPPER(LTRIM(RTRIM(
            ISNULL(dbo.fn_UPR_NormalizeStreetNumber(LTRIM(RTRIM(s.PremisesNumber))), N'') + N' ' +
            ISNULL(UPPER(LTRIM(RTRIM(s.PremisesStreetName))), N'') + N' ' +
            COALESCE(dbo.fn_UPR_StdStreetToken(CONVERT(NVARCHAR(50), s.PremisesStreetType)),
                   NULLIF(UPPER(LTRIM(RTRIM(s.PremisesStreetType))), N''), N'')
        ))),
        NormalizedFullAddress = UPPER(LTRIM(RTRIM(
            ISNULL(dbo.fn_UPR_NormalizeStreetNumber(LTRIM(RTRIM(s.PremisesNumber))), N'') + N' ' +
            ISNULL(UPPER(LTRIM(RTRIM(s.PremisesStreetName))), N'') + N' ' +
            COALESCE(dbo.fn_UPR_StdStreetToken(CONVERT(NVARCHAR(50), s.PremisesStreetType)),
                   NULLIF(UPPER(LTRIM(RTRIM(s.PremisesStreetType))), N''), N'') + N' ' +
            ISNULL(UPPER(LTRIM(RTRIM(s.PremisesCity))), N'') + N' ' +
            ISNULL(LEFT(REPLACE(dbo.fn_UPR_NormalizeZipCode(s.PremisesZipCode), N'-', N''), 5), N'')
        ))),
        HasRequiredAddress   = CASE
            WHEN NULLIF(UPPER(LTRIM(RTRIM(s.PremisesStreetName))), N'') IS NULL THEN 0
            WHEN dbo.fn_UPR_IsValidStreetNumber(s.PremisesNumber) = 0 THEN 0
            ELSE 1
        END
    INTO #SDAT
    /* R15: source text cleaned once; a CondoUnit of 'NULL' text is no unit. */
    FROM (
        SELECT src.RealPropertyTaxInformationID,
            AccountNumber      = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.AccountNumber))), N''), N'NULL'),
            Parcel             = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.Parcel))), N''), N'NULL'),
            PremisesNumber     = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.PremisesNumber))), N''), N'NULL'),
            PremisesStreetName = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.PremisesStreetName))), N''), N'NULL'),
            PremisesStreetType = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.PremisesStreetType))), N''), N'NULL'),
            CondoUnit          = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.CondoUnit))), N''), N'NULL'),
            PremisesCity       = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.PremisesCity))), N''), N'NULL'),
            PremisesState      = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.PremisesState))), N''), N'NULL'),
            PremisesZipCode    = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.PremisesZipCode))), N''), N'NULL'),
            Owner              = NULLIF(NULLIF(LTRIM(RTRIM(CONVERT(NVARCHAR(4000), src.Owner))), N''), N'NULL'),
            src.YearBuilt, src.DwellingUnits
        FROM dbo.SDATIncomingTableX1 src
    ) s;
END TRY
BEGIN CATCH
    SET @ErrorMessage = N'Cannot read SDAT source: ' + ERROR_MESSAGE()
        + N' - verify dbo.SDATIncomingTableX1.';
    THROW 50011, @ErrorMessage, 1;
END CATCH;

SET @SDATRead = (SELECT COUNT(*) FROM #SDAT);
PRINT N'Step 3 complete - SDAT rows: ' + CONVERT(NVARCHAR(20), @SDATRead);

/* ============================================================================
   4. BUILD #Stage (UNION MA + SDAT) + validate + PathType + GroupKey
   ============================================================================ */
PRINT N'Step 4: Build #Stage unified rows, validate, assign PathType/GroupKey...';

IF OBJECT_ID('tempdb..#Stage') IS NOT NULL DROP TABLE #Stage;

CREATE TABLE #Stage (
    StageKey                INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    SourceSystem            VARCHAR(50)  NOT NULL,
    SourceRecordID          VARCHAR(150) NOT NULL,
    MasterAddressID         INT          NULL,
    KdatRecordID            INT          NULL,
    AccountNumber           VARCHAR(50)  NULL,
    ParcelID                NVARCHAR(50) NULL,
    StreetNumber            VARCHAR(20)  NULL,
    StreetName              VARCHAR(200) NULL,
    StreetType              VARCHAR(30)  NULL,
    City                    VARCHAR(100) NULL,
    [State]                 CHAR(2)      NULL,
    ZipCode                 VARCHAR(10)  NULL,
    UnitNumber              VARCHAR(50)  NULL,
    CondoUnit               VARCHAR(50)  NULL,
    PropertyType            NVARCHAR(6)  NULL,
    RawPropertyType         NVARCHAR(128) NULL,
    OwnerName               NVARCHAR(200) NULL,
    YearBuilt               SMALLINT     NULL,
    DwellingUnits           INT          NULL,
    YCoordinate             INT          NULL,
    XCoordinate             INT          NULL,
    NormalizedStreetAddress NVARCHAR(300) NULL,
    NormalizedFullAddress   NVARCHAR(300) NULL,
    HasRequiredAddress      BIT          NOT NULL,
    IsValid                 BIT          NOT NULL CONSTRAINT DF_Stage_IsValid DEFAULT (0),
    ReviewReason            NVARCHAR(255) NULL,
    PathType                VARCHAR(20)  NULL,  /* COMPLEX | PROPERTY | CONDO */
    GroupKey                NVARCHAR(450) NULL,
    DistinctAddrOnAccount   INT          NULL,
    HasMAAccount            BIT          NOT NULL DEFAULT (0),
    ClassificationReason    NVARCHAR(255) NULL,
    /* All valid rows on a qualifying account inherit MA's type and Complex
       group, including blank/different MA types and default SDAT Condo rows. */
    IsComplexAccount        BIT          NOT NULL CONSTRAINT DF_Stage_IsComplexAccount DEFAULT (0),
    /* R11: C Number of a candidate Complex (MA rows only). */
    CNumber                 VARCHAR(50)  NULL,
    /* R11: SDAT condo row placed under a validated C Number Building. Its own
       account/owner/parcel belong to the Unit, never to the parent. */
    IsAddressMatchedUnit    BIT          NOT NULL CONSTRAINT DF_Stage_IsAddressMatchedUnit DEFAULT (0),
    /* R11: incoming normalized full address before Building consolidation. */
    SourceFullAddress       NVARCHAR(300) NULL,
    /* R15: spelling-tolerant street key and how a shared-account SDAT row was placed. */
    LooseStreetKey          NVARCHAR(260) NULL,
    SdatMatchMethod         VARCHAR(30)  NULL,
    /* R16: SDAT condo record without CondoUnit, loaded as a flagged Property. */
    CondoUnitNull           BIT          NOT NULL CONSTRAINT DF_Stage_CondoUnitNull DEFAULT (0),
    CondoWithoutUnit        BIT          NOT NULL CONSTRAINT DF_Stage_CondoWithoutUnit DEFAULT (0)
);

INSERT INTO #Stage (
    SourceSystem, SourceRecordID, MasterAddressID, KdatRecordID, AccountNumber, ParcelID,
    StreetNumber, StreetName, StreetType, City, [State], ZipCode,
    UnitNumber, CondoUnit, PropertyType, RawPropertyType, OwnerName, YearBuilt, DwellingUnits,
    YCoordinate, XCoordinate, NormalizedStreetAddress, NormalizedFullAddress, HasRequiredAddress
)
/* LEFT() on every text column: the SDAT incoming table is NVARCHAR(MAX) in the
   client schema, so any wide value would otherwise abort the load with
   "String or binary data would be truncated". */
SELECT
    SourceSystem, LEFT(SourceRecordID, 150), MasterAddressID_Out, KdatRecordID,
    LEFT(AccountNumber, 50), LEFT(ParcelID, 50),
    LEFT(StreetNumber, 20), LEFT(StreetName, 200), LEFT(StreetType, 30),
    LEFT(City, 100), LEFT([State], 2), LEFT(ZipCode, 10),
    LEFT(UnitNumber, 50), LEFT(CondoUnit, 50), LEFT(PropertyType, 6), LEFT(PropertyTypeRaw, 128),
    LEFT(OwnerName, 200), YearBuilt, DwellingUnits,
    YCoordinate, XCoordinate,
    LEFT(NormalizedStreetAddress, 300), LEFT(NormalizedFullAddress, 300), HasRequiredAddress
FROM #MA
UNION ALL
SELECT
    SourceSystem, LEFT(SourceRecordID, 150), MasterAddressID_Out, KdatRecordID,
    LEFT(AccountNumber, 50), LEFT(ParcelID, 50),
    LEFT(StreetNumber, 20), LEFT(StreetName, 200), LEFT(StreetType, 30),
    LEFT(City, 100), LEFT([State], 2), LEFT(ZipCode, 10),
    LEFT(UnitNumber, 50), LEFT(CondoUnit, 50), LEFT(PropertyType, 6), LEFT(PropertyTypeRaw, 128),
    LEFT(OwnerName, 200), YearBuilt, DwellingUnits,
    YCoordinate, XCoordinate,
    LEFT(NormalizedStreetAddress, 300), LEFT(NormalizedFullAddress, 300), HasRequiredAddress
FROM #SDAT;

SET @StageRows = (SELECT COUNT(*) FROM #Stage);
CREATE INDEX IX_Stage_Account_Source ON #Stage (AccountNumber, SourceSystem);

/* SEARCH-002: do not silently split an existing hierarchy whose old normalizer
   discarded account digits. Reconcile affected source links/accounts first. */
/* R16: same rule, written so a rerun does not call the function per joined row.
   Only an account that differs from its own normalized form can match the second
   case; only 9-12 digit incoming accounts can match the first. */
IF OBJECT_ID('tempdb..#OldAccount') IS NOT NULL DROP TABLE #OldAccount;
SELECT n.UPRID, n.Norm INTO #OldAccount
FROM (SELECT u.UPRID, u.AccountNumber, Norm = dbo.fn_UPR_NormalizeSDATAccount(u.AccountNumber)
      FROM dbo.UPR u WHERE u.AccountNumber IS NOT NULL) n
WHERE n.Norm <> n.AccountNumber;
IF EXISTS (
    SELECT 1 FROM #Stage s
    JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = s.SourceSystem
        AND x.IdentifierType = N'SOURCE_RECORD_ID' AND x.IdentifierValue = s.SourceRecordID
    JOIN dbo.UPR_CLOSURE cl ON cl.DescendantUPRID = x.UPRID
    JOIN dbo.UPR u ON u.UPRID = cl.AncestorUPRID
    WHERE LEN(s.AccountNumber) BETWEEN 9 AND 12
      AND s.AccountNumber NOT LIKE N'%[^0-9]%'
      AND u.AccountNumber = RIGHT(s.AccountNumber, 8)
)
OR EXISTS (
    SELECT 1 FROM #OldAccount o
    JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = o.UPRID
    JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = cl.DescendantUPRID AND x.IdentifierType = N'SOURCE_RECORD_ID'
    JOIN #Stage s ON s.SourceSystem = x.SourceSystem AND s.SourceRecordID = x.IdentifierValue
        AND s.AccountNumber = o.Norm
)
    THROW 50002, 'Existing source links use a truncated account or newly normalized formatted account. Reconcile UPR accounts and source mappings before loading.', 1;

/* Repair ANY leftover generated UnitNumber - legacy N'MA-<id>' / N'SD-<id>'
   labels and the earlier N'N/A' placeholder - even when its exact source row is
   no longer in the current incoming batch. No assumed data (client, November
   2026): a Unit without a source unit number has NULL UnitNumber.
   Keep the existing Unit/UPR IDs and links. Skip only when another CURRENT
   linked source record proves a real unit value for this same Unit. */
UPDATE un
SET UnitNumber = NULL, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UNIT',inserted.[UPRID],inserted.[UnitID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UnitID = ' + CASE WHEN deleted.[UnitID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN deleted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitTypeCode = ' + CASE WHEN deleted.[UnitTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FloorNumber = ' + CASE WHEN deleted.[FloorNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[FloorNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BedroomCount = ' + CASE WHEN deleted.[BedroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BedroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BathroomCount = ' + CASE WHEN deleted.[BathroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BathroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'HasLegalIdentity = ' + CASE WHEN deleted.[HasLegalIdentity] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[HasLegalIdentity],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UnitID = ' + CASE WHEN inserted.[UnitID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN inserted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitTypeCode = ' + CASE WHEN inserted.[UnitTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FloorNumber = ' + CASE WHEN inserted.[FloorNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[FloorNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BedroomCount = ' + CASE WHEN inserted.[BedroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BedroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BathroomCount = ' + CASE WHEN inserted.[BathroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BathroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'HasLegalIdentity = ' + CASE WHEN inserted.[HasLegalIdentity] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[HasLegalIdentity],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.UNIT un
INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = un.UPRID
    AND x.IdentifierType = N'SOURCE_RECORD_ID'
WHERE (
        (x.SourceSystem = N'ADDRESS_MASTER' AND un.UnitNumber LIKE N'MA-%'
         AND SUBSTRING(un.UnitNumber, 4, 50) NOT LIKE N'%[^0-9]%')
     OR (x.SourceSystem = N'KDAT' AND un.UnitNumber LIKE N'SD-%'
         AND SUBSTRING(un.UnitNumber, 4, 50) NOT LIKE N'%[^0-9]%')
     OR un.UnitNumber = N'N/A'
      )
  AND NOT EXISTS (
      SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF other
      INNER JOIN #Stage os ON os.SourceSystem = other.SourceSystem AND os.SourceRecordID = other.IdentifierValue
      WHERE other.UPRID = un.UPRID AND other.IdentifierType = N'SOURCE_RECORD_ID'
        AND (os.UnitNumber IS NOT NULL OR os.CondoUnit IS NOT NULL)
  );

/* Placeholder parcels -> NULL */
UPDATE #Stage
SET ParcelID = NULL
WHERE ParcelID IS NOT NULL
  AND (
        REPLACE(ParcelID, N'0', N'') = N''
     OR UPPER(LTRIM(RTRIM(ParcelID))) IN (N'NULL', N'N/A', N'NA', N'NONE')
  );

/* Distinct street addresses per account; City/ZIP variants are not buildings.
   Counted on MA rows only: the Complex rule is "MA MultiFamily + Account# +
   2+ distinct building addresses". Counting SDAT premises addresses too would
   create false Complexes when SDAT spells the same address differently. */
IF OBJECT_ID('tempdb..#AcctAddrCnt') IS NOT NULL DROP TABLE #AcctAddrCnt;
SELECT
    AccountNumber,
    COUNT(*) AS MARowCount,
    SUM(CASE WHEN HasRequiredAddress = 1 THEN 1 ELSE 0 END) AS ValidMARowCount,
    COUNT(DISTINCT CASE WHEN HasRequiredAddress = 1 THEN NormalizedStreetAddress END) AS DistinctAddrCnt,
    /* Does the account carry at least one MA MultiFamily / Apartment row? */
    MAX(CASE WHEN HasRequiredAddress = 1 AND PropertyType IN (N'MULTI', N'APT') THEN 1 ELSE 0 END) AS HasMultiFamilyRow,
    COALESCE(MAX(CASE WHEN HasRequiredAddress = 1 AND PropertyType = N'MULTI' THEN PropertyType END),
             MAX(CASE WHEN HasRequiredAddress = 1 AND PropertyType = N'APT' THEN PropertyType END)) AS ComplexPropertyType
INTO #AcctAddrCnt
FROM #Stage
WHERE AccountNumber IS NOT NULL
  AND SourceSystem = N'ADDRESS_MASTER'
GROUP BY AccountNumber;
CREATE UNIQUE INDEX IX_AcctAddrCnt_Account ON #AcctAddrCnt (AccountNumber);

/* An account is a Complex (rule 2) when it has an MA MultiFamily/Apartment row
   and 2+ distinct MA building addresses. Flag every staged row on that account -
   MA and SDAT alike - so its condo-typed rows join the Complex, not a new Condo. */
UPDATE s
SET s.DistinctAddrOnAccount = a.DistinctAddrCnt, s.HasMAAccount = 1,
    s.PropertyType = CASE WHEN a.HasMultiFamilyRow = 1 AND a.DistinctAddrCnt > 1
                         THEN a.ComplexPropertyType ELSE s.PropertyType END,
    s.IsComplexAccount = CASE
        WHEN a.HasMultiFamilyRow = 1 AND a.DistinctAddrCnt > 1 THEN 1 ELSE 0 END
FROM #Stage s
INNER JOIN #AcctAddrCnt a ON a.AccountNumber = s.AccountNumber;

/*
   IsValid for UPR write:
     - AccountNumber required (client rule: no account -> reject to Review_Q, never in UPR)
     - required address present
     - City, ZIP and parcel may be missing; never fill them with guesses
   Missing ParcelID is accepted and never causes a Review_Q entry by itself.
*/
UPDATE #Stage
SET
    IsValid = CASE
        WHEN AccountNumber IS NULL THEN 0
        WHEN HasRequiredAddress = 0 THEN 0
        ELSE 1
    END,
    ReviewReason = CASE
        WHEN AccountNumber IS NULL THEN N'INSUFFICIENT_DATA'
        WHEN HasRequiredAddress = 0 THEN N'NO_ADDRESS_MATCH'
        ELSE NULL
    END;

/* AccountNumber is guaranteed non-NULL here - rows without one are IsValid = 0
   (rejected to Review_Q, never in UPR). GroupKey no longer needs a NOACCT branch. */
UPDATE s
SET
    PathType = CASE
        /* MA's account decision owns EVERY row, including mixed MA types. */
        WHEN s.IsComplexAccount = 1 THEN N'COMPLEX'
        WHEN s.PropertyType = N'CONDO' OR s.CondoUnit IS NOT NULL THEN N'CONDO'
        WHEN s.PropertyType IN (N'MULTI', N'APT')
         AND ISNULL(s.DistinctAddrOnAccount, 0) > 1 THEN N'COMPLEX'
        ELSE N'PROPERTY'
    END,
    GroupKey = CASE
        WHEN s.IsComplexAccount = 1 THEN
            N'COMPLEX|' + s.AccountNumber
        WHEN s.PropertyType = N'CONDO' OR s.CondoUnit IS NOT NULL THEN
            N'CONDO|' + s.AccountNumber
        WHEN s.PropertyType IN (N'MULTI', N'APT')
         AND ISNULL(s.DistinctAddrOnAccount, 0) > 1 THEN
            N'COMPLEX|' + s.AccountNumber
        ELSE
            N'PROPERTY|' + s.AccountNumber + N'|' + ISNULL(s.NormalizedFullAddress, N'')
    END
FROM #Stage s
WHERE s.IsValid = 1
  AND (s.SourceSystem = N'ADDRESS_MASTER' OR s.HasMAAccount = 0 OR s.IsComplexAccount = 1);

/* R17: MA's LUCategory decides MA accounts, with or without unit numbers. (R16
   turned an MA Condo account without any unit number into a Property; withdrawn,
   the CondoUnit rule is for SDAT records only.) */

/* MA groups exist before shared SDAT accounts are considered. SDAT never
   gets its default Condo classification when MA already owns the account.
   SDAT_MA_MATCH_BEGIN
   An SDAT row whose account is in MA is placed by the best tier found among the
   MA rows of the SAME account:
     0 FULL_ADDRESS    same full address
     1 STREET_ADDRESS  same street address (City/ZIP may differ)
     2 MA_CONDO        the account is an MA Condo
     3 STREET_SPELLING same street apart from spaces/punctuation/direction word
                       (R15; joins the MA Building's address)
     4 ACCOUNT_ONLY    no address match, but the account has ONE MA group (R15)
   Several MA groups at tier 0-2 = AMBIGUOUS_CANDIDATES (review). No MA group at
   all, or several groups without an exact address match = OWN_PROPERTY: the
   row is loaded as its own Property at its SDAT address (R15; before R15 these
   rows went to Review_Q as NO_ADDRESS_MATCH). */
/* The spelling key is needed only on accounts with an SDAT row that has no
   tier 0-2 candidate (most rows match exactly), so compute it only there. */
UPDATE s SET LooseStreetKey = dbo.fn_UPR_LooseStreetKey(s.StreetNumber, s.StreetName)
FROM #Stage s
WHERE s.IsValid = 1 AND EXISTS (
    SELECT 1 FROM #Stage sd
    WHERE sd.AccountNumber = s.AccountNumber AND sd.SourceSystem = N'KDAT' AND sd.IsValid = 1
      AND sd.HasMAAccount = 1 AND sd.IsComplexAccount = 0 AND sd.GroupKey IS NULL
      AND NOT EXISTS (
          SELECT 1 FROM #Stage ma
          WHERE ma.AccountNumber = sd.AccountNumber AND ma.SourceSystem = N'ADDRESS_MASTER'
            AND ma.IsValid = 1
            AND (ma.NormalizedStreetAddress = sd.NormalizedStreetAddress OR ma.PathType = N'CONDO')));

IF OBJECT_ID('tempdb..#SDATMaMatch') IS NOT NULL DROP TABLE #SDATMaMatch;
;WITH Candidates AS (
    SELECT sd.StageKey, ma.GroupKey, ma.PathType, ma.PropertyType,
        MAFullAddress = ma.NormalizedFullAddress,
        MatchTier = CASE
            WHEN ma.NormalizedFullAddress = sd.NormalizedFullAddress THEN 0
            WHEN ma.NormalizedStreetAddress = sd.NormalizedStreetAddress THEN 1
            WHEN ma.PathType = N'CONDO' THEN 2
            WHEN ma.LooseStreetKey = sd.LooseStreetKey THEN 3
            ELSE 4 END
    FROM #Stage sd
    INNER JOIN #Stage ma ON ma.AccountNumber = sd.AccountNumber
        AND ma.SourceSystem = N'ADDRESS_MASTER' AND ma.IsValid = 1
    WHERE sd.SourceSystem = N'KDAT' AND sd.IsValid = 1
      AND sd.HasMAAccount = 1 AND sd.IsComplexAccount = 0
), Ranked AS (
    SELECT *, MatchRank = DENSE_RANK() OVER (PARTITION BY StageKey ORDER BY MatchTier)
    FROM Candidates
)
SELECT StageKey, MatchTier = MIN(MatchTier), MatchingGroups = COUNT(DISTINCT GroupKey),
    MatchingTypes = COUNT(DISTINCT PropertyType),
    GroupKey = MAX(GroupKey), PathType = MAX(PathType), PropertyType = MAX(PropertyType),
    MAFullAddresses = COUNT(DISTINCT MAFullAddress), MAFullAddress = MIN(MAFullAddress)
INTO #SDATMaMatch FROM Ranked WHERE MatchRank = 1 GROUP BY StageKey;
CREATE UNIQUE INDEX IX_SDATMaMatch_StageKey ON #SDATMaMatch (StageKey);

UPDATE sd SET GroupKey = m.GroupKey, PathType = m.PathType, PropertyType = m.PropertyType,
    SdatMatchMethod = CASE m.MatchTier WHEN 0 THEN 'FULL_ADDRESS' WHEN 1 THEN 'STREET_ADDRESS'
        WHEN 2 THEN 'MA_CONDO' WHEN 3 THEN 'STREET_SPELLING' ELSE 'ACCOUNT_ONLY' END,
    /* Tiers 3-4 join the MA Building instead of creating a second one for the SDAT
       spelling; the SDAT address is kept as SourceFullAddress (as R11 does). */
    SourceFullAddress = CASE WHEN m.MatchTier >= 3 AND m.MAFullAddresses = 1
        AND m.MAFullAddress <> sd.NormalizedFullAddress THEN sd.NormalizedFullAddress END,
    NormalizedFullAddress = CASE WHEN m.MatchTier >= 3 AND m.MAFullAddresses = 1
        THEN m.MAFullAddress ELSE sd.NormalizedFullAddress END
FROM #Stage sd INNER JOIN #SDATMaMatch m ON m.StageKey = sd.StageKey
WHERE m.MatchingGroups = 1 AND m.MatchingTypes <= 1;

/* OWN_PROPERTY: valid account + valid address, but no single MA group to join. */
UPDATE sd SET PathType = N'PROPERTY', SdatMatchMethod = 'OWN_PROPERTY',
    GroupKey = N'PROPERTY|' + sd.AccountNumber + N'|' + ISNULL(sd.NormalizedFullAddress, N''),
    PropertyType = acct.PropertyType
FROM #Stage sd
LEFT JOIN #SDATMaMatch m ON m.StageKey = sd.StageKey
OUTER APPLY (
    SELECT PropertyType = CASE WHEN COUNT(DISTINCT ma.PropertyType) = 1 THEN MAX(ma.PropertyType) END
    FROM #Stage ma
    WHERE ma.AccountNumber = sd.AccountNumber AND ma.SourceSystem = N'ADDRESS_MASTER'
      AND ma.IsValid = 1 AND ma.PathType = N'PROPERTY'
) acct
WHERE sd.IsValid = 1 AND sd.SourceSystem = N'KDAT' AND sd.HasMAAccount = 1
  AND sd.IsComplexAccount = 0 AND sd.GroupKey IS NULL
  AND (m.StageKey IS NULL OR m.MatchTier >= 3);

UPDATE sd SET IsValid = 0, ReviewReason = N'AMBIGUOUS_CANDIDATES'
FROM #Stage sd
WHERE sd.IsValid = 1 AND sd.SourceSystem = N'KDAT' AND sd.HasMAAccount = 1
  AND sd.IsComplexAccount = 0 AND sd.GroupKey IS NULL;
/* SDAT_MA_MATCH_END */


/* R11 C Number Buildings. A C-number MA account with a MultiFamily/Apartment
   row is a candidate Complex; its distinct MA street addresses are candidate
   Buildings. SDAT condo rows on accounts unknown to MA are matched to those
   Buildings by street address. Only VALIDATED, unambiguous matches change the
   hierarchy; every other row keeps its R10 path and is reported. */
/* CNUMBER_BUILDINGS_BEGIN */
UPDATE s SET CNumber = s.AccountNumber
FROM #Stage s
INNER JOIN #AcctAddrCnt a ON a.AccountNumber = s.AccountNumber
WHERE s.SourceSystem = N'ADDRESS_MASTER' AND s.IsValid = 1
  AND s.AccountNumber LIKE N'C[0-9]%' AND a.HasMultiFamilyRow = 1;

CREATE INDEX IX_Stage_StreetAddress ON #Stage (NormalizedStreetAddress) WHERE IsValid = 1;

IF OBJECT_ID('tempdb..#CNumberBuilding') IS NOT NULL DROP TABLE #CNumberBuilding;
SELECT
    s.CNumber,
    s.NormalizedStreetAddress,
    PathType = MAX(s.PathType),
    MARows = COUNT(*),
    ZipCount = COUNT(DISTINCT LEFT(REPLACE(s.ZipCode, N'-', N''), 5)),
    Zip5 = MAX(LEFT(REPLACE(s.ZipCode, N'-', N''), 5)),
    FullAddressVariants = COUNT(DISTINCT s.NormalizedFullAddress),
    CoordinatePairs = COUNT(DISTINCT CASE WHEN s.XCoordinate IS NOT NULL AND s.YCoordinate IS NOT NULL
        THEN CONVERT(VARCHAR(12), s.XCoordinate) + ',' + CONVERT(VARCHAR(12), s.YCoordinate) END),
    BuildingAddress = CAST(NULL AS NVARCHAR(300)),
    GroupKey = CAST(NULL AS NVARCHAR(450)),
    ValidationStatus = CAST(NULL AS VARCHAR(30)),
    SDATUnitsAssigned = 0
INTO #CNumberBuilding
FROM #Stage s
WHERE s.CNumber IS NOT NULL
GROUP BY s.CNumber, s.NormalizedStreetAddress;
CREATE UNIQUE CLUSTERED INDEX IX_CNumberBuilding ON #CNumberBuilding (NormalizedStreetAddress, CNumber);

/* One Building address per street address: prefer a variant with City and ZIP,
   then the most frequent MA variant, then the lowest text for a stable choice. */
UPDATE b SET BuildingAddress = r.NormalizedFullAddress, GroupKey = r.GroupKey
FROM #CNumberBuilding b
CROSS APPLY (
    SELECT TOP (1) s.NormalizedFullAddress, GroupKey = MIN(s.GroupKey)
    FROM #Stage s
    WHERE s.CNumber = b.CNumber AND s.NormalizedStreetAddress = b.NormalizedStreetAddress
    GROUP BY s.NormalizedFullAddress
    ORDER BY CASE WHEN MAX(s.City) IS NOT NULL AND MAX(s.ZipCode) IS NOT NULL THEN 0 ELSE 1 END,
        COUNT(*) DESC, s.NormalizedFullAddress
) r;

UPDATE b SET ValidationStatus = CASE
    WHEN b.ZipCount > 1 THEN 'ZIP_CONFLICT'
    WHEN EXISTS (
        SELECT 1 FROM #Stage o
        WHERE o.NormalizedStreetAddress = b.NormalizedStreetAddress AND o.IsValid = 1
          AND o.SourceSystem = N'ADDRESS_MASTER' AND o.AccountNumber <> b.CNumber
          AND (b.Zip5 IS NULL OR o.ZipCode IS NULL OR LEFT(REPLACE(o.ZipCode, N'-', N''), 5) = b.Zip5))
        THEN 'SHARED_WITH_OTHER_ACCOUNT'
    /* Step 6 sends such a Complex to review; do not attach SDAT units to it. */
    WHEN b.PathType = N'COMPLEX' AND EXISTS (
        SELECT 1 FROM dbo.UPR u WHERE u.AccountNumber = b.CNumber AND u.ParentUPRID IS NULL
          AND u.EntityTypeID IN (@EtCondo, @EtProperty))
        THEN 'EXISTING_ROOT_REVIEW'
    ELSE 'VALIDATED' END
FROM #CNumberBuilding b;

IF OBJECT_ID('tempdb..#CNumberSdatMatch') IS NOT NULL DROP TABLE #CNumberSdatMatch;
SELECT
    sd.StageKey,
    CandidateBuildings = COUNT(*),
    ValidatedBuildings = SUM(CASE WHEN b.ValidationStatus = 'VALIDATED' THEN 1 ELSE 0 END),
    CNumber = MIN(b.CNumber),
    NormalizedStreetAddress = MIN(b.NormalizedStreetAddress),
    Outcome = CAST(NULL AS VARCHAR(30))
INTO #CNumberSdatMatch
FROM #Stage sd
INNER JOIN #CNumberBuilding b ON b.NormalizedStreetAddress = sd.NormalizedStreetAddress
    AND (b.Zip5 IS NULL OR sd.ZipCode IS NULL OR LEFT(REPLACE(sd.ZipCode, N'-', N''), 5) = b.Zip5)
WHERE sd.SourceSystem = N'KDAT' AND sd.IsValid = 1 AND sd.HasMAAccount = 0
GROUP BY sd.StageKey;
CREATE UNIQUE CLUSTERED INDEX IX_CNumberSdatMatch ON #CNumberSdatMatch (StageKey);

/* R17 (client, December 3): the C Number grouping of the MA record at this
   address decides, with or without a CondoUnit (before: NO_CONDO_UNIT, own path). */
UPDATE m SET Outcome = CASE
    WHEN m.CandidateBuildings > 1 THEN 'AMBIGUOUS_BUILDING'
    WHEN m.ValidatedBuildings = 0 THEN 'BUILDING_NOT_VALIDATED'
    /* Moving an already loaded Unit to another root is a review decision. */
    WHEN EXISTS (
        SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x
        WHERE x.SourceSystem = sd.SourceSystem AND x.IdentifierType = N'SOURCE_RECORD_ID'
          AND x.IdentifierValue = sd.SourceRecordID
          AND NOT EXISTS (
              SELECT 1 FROM dbo.UPR_CLOSURE cl
              INNER JOIN dbo.UPR r ON r.UPRID = cl.AncestorUPRID
              WHERE cl.DescendantUPRID = x.UPRID AND r.ParentUPRID IS NULL
                AND r.AccountNumber = m.CNumber))
        THEN 'LOADED_ELSEWHERE'
    ELSE 'ASSIGNED' END
FROM #CNumberSdatMatch m
INNER JOIN #Stage sd ON sd.StageKey = m.StageKey;

/* Consolidate City/ZIP variants of a validated Complex street address. */
UPDATE s SET SourceFullAddress = s.NormalizedFullAddress, NormalizedFullAddress = b.BuildingAddress
FROM #Stage s
INNER JOIN #CNumberBuilding b ON b.CNumber = s.CNumber
    AND b.NormalizedStreetAddress = s.NormalizedStreetAddress
WHERE b.ValidationStatus = 'VALIDATED' AND s.PathType = N'COMPLEX'
  AND s.NormalizedFullAddress <> b.BuildingAddress;

/* The matched condo row joins the Building's group and MA classification. */
UPDATE sd SET GroupKey = b.GroupKey, PathType = g.PathType, PropertyType = g.PropertyType,
    SourceFullAddress = sd.NormalizedFullAddress, NormalizedFullAddress = b.BuildingAddress,
    IsAddressMatchedUnit = 1
FROM #Stage sd
INNER JOIN #CNumberSdatMatch m ON m.StageKey = sd.StageKey AND m.Outcome = 'ASSIGNED'
INNER JOIN #CNumberBuilding b ON b.CNumber = m.CNumber
    AND b.NormalizedStreetAddress = m.NormalizedStreetAddress
CROSS APPLY (
    SELECT TOP (1) ma.PathType, ma.PropertyType FROM #Stage ma
    WHERE ma.GroupKey = b.GroupKey AND ma.SourceSystem = N'ADDRESS_MASTER' AND ma.IsValid = 1
    ORDER BY ma.StageKey
) g;

UPDATE b SET SDATUnitsAssigned = x.Assigned
FROM #CNumberBuilding b
INNER JOIN (
    SELECT CNumber, NormalizedStreetAddress, Assigned = COUNT(*)
    FROM #CNumberSdatMatch WHERE Outcome = 'ASSIGNED'
    GROUP BY CNumber, NormalizedStreetAddress
) x ON x.CNumber = b.CNumber AND x.NormalizedStreetAddress = b.NormalizedStreetAddress;
/* CNUMBER_BUILDINGS_END */

/* CONDO_WITHOUT_UNIT_BEGIN
   R19 (client, 2026-12-10): a Condo record without a unit number is a Property.
   Every row on the Condo path that has neither a CondoUnit nor a Unit value - an
   MA row with LUCategory Condo, or an SDAT row that follows an MA Condo - loads as
   Property -> Building of type CONDO, one Property per account and street address
   (an MA/SDAT blank pair shares it), no Unit. Rows with a unit number stay Units of
   the Condo. Runs after SDAT matching and C Number, so SDAT rows still find their
   MA Condo first. */
UPDATE #Stage SET PathType = N'PROPERTY', CondoWithoutUnit = 1,
    PropertyType = ISNULL(PropertyType, N'CONDO'),
    GroupKey = N'PROPERTY|' + AccountNumber + N'|' + ISNULL(NormalizedFullAddress, N'')
WHERE IsValid = 1 AND PathType = N'CONDO'
  AND NULLIF(LTRIM(RTRIM(CondoUnit)), N'') IS NULL
  AND NULLIF(LTRIM(RTRIM(UnitNumber)), N'') IS NULL;
/* CONDO_WITHOUT_UNIT_END */

/* MA_ADDRESS_TYPE_BEGIN
   R19 (client, 2026-12-10): an SDAT row without CondoUnit whose account is not in MA
   and that is not at a C Number Building address ("Unless there is CNUMBER": there
   the C Number rule decides, and a row it cannot place - LOADED_ELSEWHERE, ambiguous,
   not validated - stays a flagged Property as in R17), at a street address that MA
   has under another account, takes the type of that MA record (its LUCategory) and
   is not flagged. It keeps its own record (account, owner, parcel) and is not joined
   to the MA record. MA rows at the address with different types: no type is taken,
   the row stays a flagged Property of type UNKNWN (counted). An SDAT row with a
   CondoUnit stays a Condo ("All SDAT with CondoUnit value go as Condo"). */
IF OBJECT_ID('tempdb..#MAAddressType') IS NOT NULL DROP TABLE #MAAddressType;
SELECT sd.StageKey, Types = COUNT(DISTINCT ISNULL(ma.PropertyType, N'UNKNWN')),
    PropertyType = MAX(ISNULL(ma.PropertyType, N'UNKNWN'))
INTO #MAAddressType
FROM #Stage sd
INNER JOIN #Stage ma ON ma.NormalizedStreetAddress = sd.NormalizedStreetAddress
    AND ma.SourceSystem = N'ADDRESS_MASTER' AND ma.IsValid = 1
    AND (ma.ZipCode IS NULL OR sd.ZipCode IS NULL
         OR LEFT(REPLACE(ma.ZipCode, N'-', N''), 5) = LEFT(REPLACE(sd.ZipCode, N'-', N''), 5))
WHERE sd.SourceSystem = N'KDAT' AND sd.IsValid = 1 AND sd.HasMAAccount = 0
  AND sd.IsAddressMatchedUnit = 0 AND sd.PathType = N'PROPERTY' AND sd.CondoUnit IS NULL
  AND NOT EXISTS (SELECT 1 FROM #CNumberSdatMatch c WHERE c.StageKey = sd.StageKey)
GROUP BY sd.StageKey;
UPDATE sd SET PropertyType = t.PropertyType, SdatMatchMethod = 'MA_ADDRESS_TYPE'
FROM #Stage sd INNER JOIN #MAAddressType t ON t.StageKey = sd.StageKey
WHERE t.Types = 1;
UPDATE sd SET SdatMatchMethod = 'MA_ADDRESS_TYPE_CONFLICT'
FROM #Stage sd INNER JOIN #MAAddressType t ON t.StageKey = sd.StageKey
WHERE t.Types > 1;
/* MA_ADDRESS_TYPE_END */

/* CONDO_UNIT_NULL_BEGIN
   R16 (client rule): SDAT condo records with no CondoUnit are Properties, flagged
   PROPERTY.CondoUnitInd = 1. R17 (client): SDAT records only - an SDAT row
   whose account is in MA follows MA's LUCategory / C Number grouping and is never
   flagged; MA records are never flagged. R17 (client, December 3): neither is an
   SDAT row placed as a Unit of a C Number Building by street address (above).
   R19: nor one that took its type from an MA record at the same address. */
UPDATE #Stage SET CondoUnitNull = 1
WHERE SourceSystem = N'KDAT' AND IsValid = 1 AND CondoUnit IS NULL AND PathType = N'PROPERTY'
  AND HasMAAccount = 0 AND IsAddressMatchedUnit = 0
  AND (SdatMatchMethod IS NULL OR SdatMatchMethod <> 'MA_ADDRESS_TYPE');
/* CONDO_UNIT_NULL_END */

SET @CNumberGroups = (SELECT COUNT(DISTINCT CNumber) FROM #CNumberBuilding);
SET @CNumberBuildings = (SELECT COUNT(*) FROM #CNumberBuilding);
SET @CNumberBuildingsValidated = (SELECT COUNT(*) FROM #CNumberBuilding WHERE ValidationStatus = 'VALIDATED');
SET @CNumberSdatMatched = (SELECT COUNT(*) FROM #CNumberSdatMatch);
SET @CNumberSdatAssigned = (SELECT COUNT(*) FROM #Stage WHERE IsAddressMatchedUnit = 1);
PRINT N'C Number: groups=' + CONVERT(NVARCHAR(20), @CNumberGroups)
    + N' candidate Buildings=' + CONVERT(NVARCHAR(20), @CNumberBuildings)
    + N' validated=' + CONVERT(NVARCHAR(20), @CNumberBuildingsValidated)
    + N'; SDAT rows at those addresses=' + CONVERT(NVARCHAR(20), @CNumberSdatMatched)
    + N' assigned as Units=' + CONVERT(NVARCHAR(20), @CNumberSdatAssigned);

UPDATE s SET ClassificationReason = CASE
    WHEN IsValid = 0 AND AccountNumber IS NULL THEN N'Rejected: no account number'
    WHEN IsValid = 0 AND HasRequiredAddress = 0 AND NULLIF(LTRIM(RTRIM(StreetName)), N'') IS NULL
        THEN N'Rejected: street name missing'
    WHEN IsValid = 0 AND HasRequiredAddress = 0 THEN N'Rejected: street number missing or 0'
    WHEN IsValid = 0 AND SourceSystem = N'KDAT' AND HasMAAccount = 1
        THEN N'SDAT address matches more than one MA parent of this account; review required'
    WHEN IsValid = 0 THEN N'Rejected: ' + COALESCE(ReviewReason, N'Invalid source row')
    WHEN SdatMatchMethod = 'STREET_SPELLING'
        THEN N'SDAT street matches the MA street of the same account apart from spacing/direction: MA parent and Building'
    WHEN SdatMatchMethod = 'ACCOUNT_ONLY'
        THEN N'SDAT address differs from MA; the account has one MA parent: joined it'
    WHEN SdatMatchMethod = 'OWN_PROPERTY'
        THEN N'SDAT account is in MA but no MA parent of the account has this address: own Property'
    WHEN CondoWithoutUnit = 1
        THEN N'Condo record without a unit number (MA Unit / SDAT CondoUnit blank): Property, type CONDO, not flagged'
    WHEN SdatMatchMethod = 'MA_ADDRESS_TYPE'
        THEN N'SDAT row without CondoUnit, account not in MA: type from the MA record at the same street address; Property, not flagged'
    WHEN SdatMatchMethod = 'MA_ADDRESS_TYPE_CONFLICT'
        THEN N'SDAT row without CondoUnit, account not in MA: MA records at the same street address differ in type; Property, CondoUnitInd = 1'
    WHEN IsAddressMatchedUnit = 1 AND CondoUnit IS NULL
        THEN N'SDAT row without CondoUnit at a validated C Number Building address: Unit without unit number, not flagged'
    WHEN IsAddressMatchedUnit = 1 THEN N'SDAT condo matched by street address to a validated C Number Building: Unit'
    WHEN IsComplexAccount = 1 THEN N'MA multifamily/apartment account with multiple street addresses: Complex'
    WHEN SourceSystem = N'ADDRESS_MASTER' THEN N'MA record type and address determine the parent'
    WHEN CondoUnitNull = 1 THEN N'SDAT condo record without CondoUnit: Property, CondoUnitInd = 1'
    WHEN HasMAAccount = 1 THEN N'SDAT matched the MA parent; MA classification takes precedence'
    ELSE N'SDAT-only account: Condo' END
FROM #Stage s;

/* Working indexes - #Stage is joined on GroupKey many times below */
CREATE INDEX IX_Stage_GroupKey ON #Stage (GroupKey) WHERE IsValid = 1;
CREATE INDEX IX_Stage_Source ON #Stage (SourceSystem, SourceRecordID);

SET @ValidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 1);
SET @InvalidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 0);
PRINT N'Step 4 complete - Stage=' + CONVERT(NVARCHAR(20), @StageRows)
    + N'; Valid=' + CONVERT(NVARCHAR(20), @ValidRows)
    + N'; Invalid=' + CONVERT(NVARCHAR(20), @InvalidRows);

/* ============================================================================
   5. Review_Q for rejected records (mapped reasons only)
   ============================================================================ */
PRINT N'Step 5: Write UPRMATCHREVIEW_Q for rejected rows...';

IF OBJECT_ID('tempdb..#ReviewSrc') IS NOT NULL DROP TABLE #ReviewSrc;
SELECT
    StageKey,
    SourceSystem,
    SourceRecordID,
    MasterAddressID,
    KdatRecordID,
    AccountNumber,
    ParcelID,
    NormalizedFullAddress,
    ReviewReason = CASE
        WHEN AccountNumber IS NULL THEN N'INSUFFICIENT_DATA'
        WHEN HasRequiredAddress = 0 THEN N'NO_ADDRESS_MATCH'
        WHEN IsValid = 0 THEN ISNULL(ReviewReason, N'OTHER')
        ELSE ISNULL(ReviewReason, N'OTHER')
    END,
    IsValid
INTO #ReviewSrc
FROM #Stage
WHERE IsValid = 0;

/* Re-run dedupe below scans UPRMATCHREVIEW_Q per row - index it or the load crawls */
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
    WHERE object_id = OBJECT_ID(N'dbo.UPRMATCHREVIEW_Q')
      AND name = N'IX_UPRMATCHREVIEW_Q_Dedupe'
)
    CREATE INDEX IX_UPRMATCHREVIEW_Q_Dedupe
        ON dbo.UPRMATCHREVIEW_Q (IncomingSourceSystem, ReasonForNoMatch, MA_Account, SDAT_AccountNumber);

INSERT INTO dbo.UPRMATCHREVIEW_Q (
    UPRID,
    IncomingSourceSystem,
    SDAT_NormalizedIncomingAddress,
    MA_NormalizedIncomingAddress,
    SDAT_ParcelID,
    MA_ParcelID,
    SDAT_AccountNumber,
    MA_Account,
    ReasonForNoMatch,
    ProcessingTimestamp,
    ReviewStatus
)

OUTPUT N'UPRMATCHREVIEW_Q',inserted.[UPRID],inserted.[UPRMatchReviewID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN inserted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN inserted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN inserted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN inserted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN inserted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN inserted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN inserted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN inserted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN inserted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN inserted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN inserted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN inserted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN inserted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    NULL,
    r.SourceSystem,
    CASE WHEN r.SourceSystem = N'KDAT' THEN ISNULL(r.NormalizedFullAddress, N'') ELSE N'' END,
    CASE WHEN r.SourceSystem = N'ADDRESS_MASTER' THEN ISNULL(r.NormalizedFullAddress, N'') ELSE N'' END,
    CASE WHEN r.SourceSystem = N'KDAT' THEN r.ParcelID ELSE NULL END,
    CASE WHEN r.SourceSystem = N'ADDRESS_MASTER' THEN r.ParcelID ELSE NULL END,
    CASE WHEN r.SourceSystem = N'KDAT' THEN LEFT(r.AccountNumber, 30) ELSE NULL END,
    CASE WHEN r.SourceSystem = N'ADDRESS_MASTER' THEN LEFT(r.AccountNumber, 30) ELSE NULL END,
    CASE
        WHEN r.ReviewReason IN (
            N'NO_SDAT_MATCH', N'NO_ADDRESS_MATCH', N'INSUFFICIENT_DATA',
            N'AMBIGUOUS_CANDIDATES', N'LOW_CONFIDENCE_ONLY', N'SOURCE_RECORD_ERROR', N'OTHER'
        ) THEN r.ReviewReason
        ELSE N'OTHER'
    END,
    @Now,
    N'PENDING_REVIEW'
FROM #ReviewSrc r
WHERE NOT EXISTS (
    SELECT 1
    FROM dbo.UPRMATCHREVIEW_Q q
    WHERE q.IncomingSourceSystem = r.SourceSystem
      AND q.ReasonForNoMatch = CASE
            WHEN r.ReviewReason IN (
                N'NO_SDAT_MATCH', N'NO_ADDRESS_MATCH', N'INSUFFICIENT_DATA',
                N'AMBIGUOUS_CANDIDATES', N'LOW_CONFIDENCE_ONLY', N'SOURCE_RECORD_ERROR', N'OTHER'
            ) THEN r.ReviewReason
            ELSE N'OTHER'
        END
      AND ISNULL(q.MA_Account, N'') = ISNULL(CASE WHEN r.SourceSystem = N'ADDRESS_MASTER' THEN LEFT(r.AccountNumber, 30) END, N'')
      AND ISNULL(q.SDAT_AccountNumber, N'') = ISNULL(CASE WHEN r.SourceSystem = N'KDAT' THEN LEFT(r.AccountNumber, 30) END, N'')
      AND ISNULL(q.MA_NormalizedIncomingAddress, N'') = ISNULL(CASE WHEN r.SourceSystem = N'ADDRESS_MASTER' THEN r.NormalizedFullAddress END, N'')
      AND ISNULL(q.SDAT_NormalizedIncomingAddress, N'') = ISNULL(CASE WHEN r.SourceSystem = N'KDAT' THEN r.NormalizedFullAddress END, N'')
);

SET @ReviewInserted = @@ROWCOUNT;
PRINT N'Step 5 complete - Review_Q rows inserted: ' + CONVERT(NVARCHAR(20), @ReviewInserted);

/* ============================================================================
   6. #ParentGroup - one row per GroupKey among valid staged rows
   ============================================================================ */
PRINT N'Step 6: Build parent groups...';

IF OBJECT_ID('tempdb..#ParentGroup') IS NOT NULL DROP TABLE #ParentGroup;

SELECT
    s.GroupKey,
    s.PathType,
    /* Address-matched SDAT condo rows describe their Unit, not the parent. */
    AccountNumber = MAX(CASE WHEN s.IsAddressMatchedUnit = 0 THEN s.AccountNumber END),
    PropertyType  = COALESCE(
        MAX(CASE WHEN s.SourceSystem = N'ADDRESS_MASTER' AND s.PropertyType = N'MULTI' THEN s.PropertyType END),
        MAX(CASE WHEN s.SourceSystem = N'ADDRESS_MASTER' AND s.PropertyType = N'APT' THEN s.PropertyType END),
        MAX(CASE WHEN s.SourceSystem = N'ADDRESS_MASTER' THEN s.PropertyType END),
        MAX(s.PropertyType),
        /* Nothing usable in the incoming record type - never invent SF */
        CASE s.PathType WHEN N'CONDO' THEN N'CONDO' WHEN N'COMPLEX' THEN N'MULTI' ELSE N'UNKNWN' END
    ),
    OwnerName = MAX(CASE WHEN s.IsAddressMatchedUnit = 0 THEN s.OwnerName END),
    /* Neither incoming table supplies a community name. */
    CommunityName = CAST(NULL AS VARCHAR(200)),
    ParcelID = MAX(CASE WHEN s.IsAddressMatchedUnit = 0 THEN s.ParcelID END),
    CondoUnitInd = MAX(CONVERT(INT, s.CondoUnitNull)),
    CondoWithoutUnit = MAX(CONVERT(INT, s.CondoWithoutUnit)),
    TypeFromMAAddress = MAX(CASE WHEN s.SdatMatchMethod = 'MA_ADDRESS_TYPE' THEN 1 ELSE 0 END),
    EntityTypeID = CASE s.PathType
        WHEN N'COMPLEX' THEN @EtComplex
        WHEN N'CONDO' THEN @EtCondo
        ELSE @EtProperty
    END
INTO #ParentGroup
FROM #Stage s
WHERE s.IsValid = 1
  AND s.GroupKey IS NOT NULL
GROUP BY s.GroupKey, s.PathType;
/* R16: joined by GroupKey several times below; without it Step 7 is quadratic. */
CREATE CLUSTERED INDEX IX_ParentGroup_GroupKey ON #ParentGroup (GroupKey);

/* Repair a source-proven, single old Condo root in place when MA now proves
   this account is a Complex. Preserve UPR/building/unit IDs and XREFs. Named
   Condos, multiple existing roots, or incompatible Unit links need review. */
IF OBJECT_ID('tempdb..#ProtectedCondoUPR') IS NOT NULL DROP TABLE #ProtectedCondoUPR;
CREATE TABLE #ProtectedCondoUPR(UPRID BIGINT NOT NULL PRIMARY KEY);
IF OBJECT_ID(N'dbo.UPR_CONDO_LEGACY',N'U') IS NOT NULL
BEGIN
    IF COL_LENGTH(N'dbo.UPR_CONDO_LEGACY',N'UPRID') IS NULL
       OR COL_LENGTH(N'dbo.UPR_CONDO_LEGACY',N'CondoName') IS NULL
        THROW 50004,'Existing Condo archive has an unfamiliar layout; review it before converting Condo roots.',1;
    EXEC sys.sp_executesql N'INSERT #ProtectedCondoUPR(UPRID)
        SELECT DISTINCT UPRID FROM dbo.UPR_CONDO_LEGACY WHERE CondoName IS NOT NULL AND UPRID IS NOT NULL;';
END;
IF COL_LENGTH(N'dbo.CONDO',N'CondoName') IS NOT NULL
    EXEC sys.sp_executesql N'INSERT #ProtectedCondoUPR(UPRID)
        SELECT DISTINCT c.UPRID FROM dbo.CONDO c WHERE c.CondoName IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM #ProtectedCondoUPR n WHERE n.UPRID=c.UPRID);';
/* Without a prior migration, a live Parcel value also needs preservation.
   Do not delete that subtype row as part of automatic reclassification. */
IF COL_LENGTH(N'dbo.CONDO',N'Parcel') IS NOT NULL
    EXEC sys.sp_executesql N'INSERT #ProtectedCondoUPR(UPRID)
        SELECT DISTINCT c.UPRID FROM dbo.CONDO c WHERE c.Parcel IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM #ProtectedCondoUPR n WHERE n.UPRID=c.UPRID);';
IF OBJECT_ID('tempdb..#CondoToComplex') IS NOT NULL DROP TABLE #CondoToComplex;
SELECT g.GroupKey, u.UPRID
INTO #CondoToComplex
FROM #ParentGroup g
INNER JOIN dbo.UPR u ON u.AccountNumber = g.AccountNumber
    AND u.ParentUPRID IS NULL AND u.EntityTypeID = @EtCondo
INNER JOIN dbo.CONDO d ON d.UPRID = u.UPRID
WHERE g.PathType = N'COMPLEX'
  AND NOT EXISTS (SELECT 1 FROM #ProtectedCondoUPR old WHERE old.UPRID = u.UPRID)
  AND (SELECT COUNT(*) FROM dbo.UPR other
       WHERE other.AccountNumber = g.AccountNumber AND other.ParentUPRID IS NULL) = 1
  AND EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x
              WHERE x.UPRID = u.UPRID AND x.SourceSystem = N'KDAT'
                AND x.IdentifierType = N'ACCOUNT_NUMBER' AND x.IdentifierValue = g.AccountNumber)
  /* Units must already sit under the Condo's Buildings (UNIT has no BuildingID). */
  AND NOT EXISTS (
      SELECT 1 FROM dbo.UPR child
      WHERE child.ParentUPRID = u.UPRID AND child.EntityTypeID = @EtUnit
  );
UPDATE u SET EntityTypeID = @EtComplex, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR',inserted.[UPRID],inserted.[UPRID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN deleted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN deleted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN deleted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN inserted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN inserted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.UPR u INNER JOIN #CondoToComplex r ON r.UPRID = u.UPRID;
DELETE d
OUTPUT N'CONDO',deleted.[UPRID],deleted.[CondoID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'CondoID = ' + CASE WHEN deleted.[CondoID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CondoID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN deleted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.CONDO d INNER JOIN #CondoToComplex r ON r.UPRID = d.UPRID;
/* Step 7 fills COMPLEX for this reused UPR; Step 12 rebuilds closure/Level.
   Statement OUTPUT retains these changes for the audit write in Step 14. */

INSERT INTO dbo.UPRMATCHREVIEW_Q
    (UPRID, IncomingSourceSystem, SDAT_NormalizedIncomingAddress, MA_NormalizedIncomingAddress,
     SDAT_AccountNumber, MA_Account, ReasonForNoMatch, ProcessingTimestamp, ReviewStatus, Decision)

OUTPUT N'UPRMATCHREVIEW_Q',inserted.[UPRID],inserted.[UPRMatchReviewID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN inserted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN inserted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN inserted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN inserted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN inserted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN inserted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN inserted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN inserted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN inserted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN inserted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN inserted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN inserted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN inserted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT u.UPRID, CASE WHEN u.EntityTypeID = @EtCondo THEN N'KDAT' ELSE N'ADDRESS_MASTER' END, N'', N'',
    CASE WHEN u.EntityTypeID = @EtCondo THEN LEFT(g.AccountNumber, 30) END,
    CASE WHEN u.EntityTypeID = @EtProperty THEN LEFT(g.AccountNumber, 30) END, N'AMBIGUOUS_CANDIDATES',
    @Now, N'PENDING_REVIEW', N'MA requires Complex; existing parents need review before loading this account. Check roots and Unit BuildingID links.'
FROM #ParentGroup g INNER JOIN dbo.UPR u ON u.AccountNumber = g.AccountNumber
    AND u.ParentUPRID IS NULL AND u.EntityTypeID IN (@EtCondo, @EtProperty)
WHERE g.PathType = N'COMPLEX'
  AND NOT EXISTS (SELECT 1 FROM dbo.UPRMATCHREVIEW_Q q WHERE q.UPRID = u.UPRID
                  AND q.Decision = N'MA requires Complex; existing parents need review before loading this account. Check roots and Unit BuildingID links.');
SET @ReviewInserted = @ReviewInserted + @@ROWCOUNT;

/* Do not build a second competing tree when existing data cannot be safely
   reclassified. Keep its staged evidence and queue the existing root IDs. */
UPDATE s SET IsValid = 0, ReviewReason = N'AMBIGUOUS_CANDIDATES',
    ClassificationReason = N'MA requires Complex; existing parent records need review before this account can load'
FROM #Stage s INNER JOIN #ParentGroup g ON g.GroupKey = s.GroupKey
WHERE g.PathType = N'COMPLEX' AND EXISTS (
    SELECT 1 FROM dbo.UPR u WHERE u.AccountNumber = g.AccountNumber AND u.ParentUPRID IS NULL
      AND u.EntityTypeID IN (@EtCondo, @EtProperty));
DELETE g FROM #ParentGroup g
WHERE NOT EXISTS (SELECT 1 FROM #Stage s WHERE s.GroupKey = g.GroupKey AND s.IsValid = 1);
SET @ValidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 1);
SET @InvalidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 0);

/* CONDO_UNIT_RECLASSIFY_BEGIN
   R16: the CondoUnit rule on records an earlier run already loaded. The root keeps
   its UPRID, Building, address, contact and source links:
     TO_PROPERTY  existing Condo root, its records now have no CondoUnit, or (R19)
                  no unit number at all (MA Unit / SDAT CondoUnit blank), or take
                  their type from the MA record at the same address
     TO_CONDO     flagged Property root, its records now have a CondoUnit, or a
                  Property of type CONDO whose records now have a unit number
   Only when the root is the account's only root, the group is the account's only
   incoming group, every linked source record is in that group and nothing was
   maintained by hand. Anything else goes to review; no second tree is built. */
IF OBJECT_ID('tempdb..#Reclassify') IS NOT NULL DROP TABLE #Reclassify;
SELECT DISTINCT g.GroupKey, g.AccountNumber, r.UPRID,
    Direction = CASE WHEN g.PathType = N'PROPERTY' THEN 'TO_PROPERTY' ELSE 'TO_CONDO' END,
    IsSafe = CONVERT(BIT, 0)
INTO #Reclassify
FROM #ParentGroup g
INNER JOIN #Stage s ON s.GroupKey = g.GroupKey AND s.IsValid = 1
INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = s.SourceSystem
    AND x.IdentifierType = N'SOURCE_RECORD_ID' AND x.IdentifierValue = s.SourceRecordID
INNER JOIN dbo.UPR_CLOSURE cl ON cl.DescendantUPRID = x.UPRID
INNER JOIN dbo.UPR r ON r.UPRID = cl.AncestorUPRID AND r.ParentUPRID IS NULL
WHERE (g.PathType = N'PROPERTY' AND (g.CondoUnitInd = 1 OR g.CondoWithoutUnit = 1 OR g.TypeFromMAAddress = 1)
       AND r.EntityTypeID = @EtCondo)
   OR (g.PathType = N'CONDO' AND r.EntityTypeID = @EtProperty
       AND EXISTS (SELECT 1 FROM dbo.PROPERTY p
                   LEFT JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeID = p.PropertyTypeID
                   WHERE p.UPRID = r.UPRID AND (p.CondoUnitInd = 1 OR pt.PropertyTypeCode = N'CONDO')));

UPDATE c SET IsSafe = 1
FROM #Reclassify c
INNER JOIN dbo.UPR u ON u.UPRID = c.UPRID AND u.AccountNumber = c.AccountNumber
WHERE (SELECT COUNT(*) FROM #Reclassify o WHERE o.UPRID = c.UPRID OR o.GroupKey = c.GroupKey) = 1
  AND (SELECT COUNT(*) FROM #ParentGroup o WHERE o.AccountNumber = c.AccountNumber) = 1
  AND (SELECT COUNT(*) FROM dbo.UPR o WHERE o.AccountNumber = c.AccountNumber AND o.ParentUPRID IS NULL) = 1
  AND NOT EXISTS (SELECT 1 FROM #ProtectedCondoUPR old WHERE old.UPRID = c.UPRID)
  AND NOT EXISTS (SELECT 1 FROM dbo.PROPERTY p WHERE p.UPRID = c.UPRID AND p.PropertyName IS NOT NULL)
  AND NOT EXISTS (
      SELECT 1 FROM dbo.UPR_CLOSURE cl
      INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = cl.DescendantUPRID AND x.IdentifierType = N'SOURCE_RECORD_ID'
      WHERE cl.AncestorUPRID = c.UPRID
        AND NOT EXISTS (SELECT 1 FROM #Stage s WHERE s.SourceSystem = x.SourceSystem
                        AND s.SourceRecordID = x.IdentifierValue AND s.IsValid = 1 AND s.GroupKey = c.GroupKey))
  /* Any Unit below must be a blank, untouched loader Unit under a Building. */
  AND NOT EXISTS (
      SELECT 1 FROM dbo.UPR_CLOSURE cl
      INNER JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID
      INNER JOIN dbo.UPR uu ON uu.UPRID = un.UPRID
      WHERE cl.AncestorUPRID = c.UPRID
        AND (c.Direction = 'TO_CONDO' OR un.UnitNumber IS NOT NULL OR un.StatusCode <> N'ACTIVE' OR un.UnitTypeCode IS NOT NULL
          OR un.FloorNumber IS NOT NULL OR un.BedroomCount IS NOT NULL OR un.BathroomCount IS NOT NULL
          OR un.HasLegalIdentity IS NOT NULL OR un.LastUpdateDate > un.CreationDate
          OR uu.AccountNumber IS NOT NULL OR uu.StatusCode <> N'ACTIVE'
          OR EXISTS (SELECT 1 FROM dbo.UPR child WHERE child.ParentUPRID = un.UPRID)
          OR NOT EXISTS (SELECT 1 FROM dbo.BUILDING b WHERE b.UPRID = uu.ParentUPRID)));

UPDATE u SET EntityTypeID = CASE c.Direction WHEN 'TO_PROPERTY' THEN @EtProperty ELSE @EtCondo END,
    LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR',inserted.[UPRID],inserted.[UPRID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN deleted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN deleted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN deleted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN inserted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN inserted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.UPR u INNER JOIN #Reclassify c ON c.UPRID = u.UPRID AND c.IsSafe = 1;
DELETE d
OUTPUT N'CONDO',deleted.[UPRID],deleted.[CondoID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'CondoID = ' + CASE WHEN deleted.[CondoID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CondoID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN deleted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.CONDO d INNER JOIN #Reclassify c ON c.UPRID = d.UPRID AND c.IsSafe = 1 AND c.Direction = 'TO_PROPERTY';
DELETE d
OUTPUT N'PROPERTY',deleted.[UPRID],deleted.[PropertyID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'PropertyID = ' + CASE WHEN deleted.[PropertyID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN deleted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN deleted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN deleted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Parcel = ' + CASE WHEN deleted.[Parcel] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Parcel],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CondoUnitInd = ' + CASE WHEN deleted.[CondoUnitInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CondoUnitInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.PROPERTY d INNER JOIN #Reclassify c ON c.UPRID = d.UPRID AND c.IsSafe = 1 AND c.Direction = 'TO_CONDO';

INSERT INTO dbo.UPRMATCHREVIEW_Q
    (UPRID, IncomingSourceSystem, SDAT_NormalizedIncomingAddress, MA_NormalizedIncomingAddress,
     SDAT_AccountNumber, MA_Account, ReasonForNoMatch, ProcessingTimestamp, ReviewStatus, Decision)

OUTPUT N'UPRMATCHREVIEW_Q',inserted.[UPRID],inserted.[UPRMatchReviewID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN inserted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN inserted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN inserted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN inserted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN inserted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN inserted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN inserted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN inserted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN inserted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN inserted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN inserted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN inserted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN inserted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
/* R19: MA rows reach this review too (MA Condo rows without a unit number); the
   source and account columns follow the group's rows (before R19: always KDAT). */
SELECT c.UPRID, CASE WHEN MAX(src.HasMA) = 1 THEN N'ADDRESS_MASTER' ELSE N'KDAT' END, N'', N'',
    CASE WHEN MAX(src.HasSDAT) = 1 THEN LEFT(MIN(c.AccountNumber), 30) END,
    CASE WHEN MAX(src.HasMA) = 1 THEN LEFT(MIN(c.AccountNumber), 30) END,
    N'AMBIGUOUS_CANDIDATES', @Now, N'PENDING_REVIEW',
    N'CondoUnit changed the Condo/Property type of a loaded record that cannot be converted safely; review its root, units and source links.'
FROM #Reclassify c
CROSS APPLY (
    SELECT HasMA = MAX(CASE WHEN s.SourceSystem = N'ADDRESS_MASTER' THEN 1 ELSE 0 END),
           HasSDAT = MAX(CASE WHEN s.SourceSystem = N'KDAT' THEN 1 ELSE 0 END)
    FROM #Stage s WHERE s.GroupKey = c.GroupKey
) src
WHERE c.IsSafe = 0
  AND NOT EXISTS (SELECT 1 FROM dbo.UPRMATCHREVIEW_Q q WHERE q.UPRID = c.UPRID
      AND q.Decision = N'CondoUnit changed the Condo/Property type of a loaded record that cannot be converted safely; review its root, units and source links.')
GROUP BY c.UPRID;
SET @ReviewInserted = @ReviewInserted + @@ROWCOUNT;
UPDATE s SET IsValid = 0, ReviewReason = N'AMBIGUOUS_CANDIDATES', CondoUnitNull = 0,
    ClassificationReason = N'CondoUnit changed the Condo/Property type of a loaded record; existing records need review first'
FROM #Stage s INNER JOIN #Reclassify c ON c.GroupKey = s.GroupKey AND c.IsSafe = 0;
DELETE g FROM #ParentGroup g
WHERE NOT EXISTS (SELECT 1 FROM #Stage s WHERE s.GroupKey = g.GroupKey AND s.IsValid = 1);
SET @ValidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 1);
SET @InvalidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 0);
DECLARE @CondoToProperty INT = (SELECT COUNT(*) FROM #Reclassify WHERE IsSafe = 1 AND Direction = 'TO_PROPERTY'),
        @PropertyToCondo INT = (SELECT COUNT(*) FROM #Reclassify WHERE IsSafe = 1 AND Direction = 'TO_CONDO'),
        @ReclassifyReview INT = (SELECT COUNT(DISTINCT UPRID) FROM #Reclassify WHERE IsSafe = 0);
/* CONDO_UNIT_RECLASSIFY_END */

/* Skip parents already present (re-run guard): same Account + EntityType for COMPLEX/CONDO;
   PROPERTY: same Account + already linked source XREF for any stage row in group */
IF OBJECT_ID('tempdb..#ParentSkip') IS NOT NULL DROP TABLE #ParentSkip;
CREATE TABLE #ParentSkip (GroupKey NVARCHAR(450) NOT NULL PRIMARY KEY, ExistingUPRID BIGINT NOT NULL);

INSERT INTO #ParentSkip (GroupKey, ExistingUPRID)
SELECT g.GroupKey, MIN(u.UPRID)
FROM #ParentGroup g
INNER JOIN dbo.UPR u
    ON u.EntityTypeID = g.EntityTypeID
   AND u.AccountNumber = g.AccountNumber
   AND g.AccountNumber IS NOT NULL
   AND g.PathType IN (N'COMPLEX', N'CONDO')
GROUP BY g.GroupKey;

INSERT INTO #ParentSkip (GroupKey, ExistingUPRID)
SELECT g.GroupKey, MIN(anc.UPRID)
FROM #ParentGroup g
INNER JOIN #Stage s ON s.GroupKey = g.GroupKey AND s.IsValid = 1
INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x
    ON x.SourceSystem = s.SourceSystem
   AND x.IdentifierType = N'SOURCE_RECORD_ID'
   AND x.IdentifierValue = s.SourceRecordID
/* The source row is linked to its Unit UPR when a unit was created for it, so
   walk up the closure to the Property parent instead of matching x.UPRID.
   The closure contains self rows, which covers rows linked to the parent. */
INNER JOIN dbo.UPR_CLOSURE cl ON cl.DescendantUPRID = x.UPRID
INNER JOIN dbo.UPR anc ON anc.UPRID = cl.AncestorUPRID AND anc.EntityTypeID = g.EntityTypeID
WHERE (g.PathType = N'PROPERTY' OR (g.PathType = N'CONDO' AND g.AccountNumber IS NULL))
  AND NOT EXISTS (SELECT 1 FROM #ParentSkip p WHERE p.GroupKey = g.GroupKey)
GROUP BY g.GroupKey;

/* LOADED_AS_OTHER_TYPE_BEGIN
   R16: every source record of this group is already linked below a root of another
   type (for example MA no longer makes the account a Complex). The skip above looks
   for the same type only, so each run used to add one more Property root. Keep the
   loaded records and send the change to review. */
IF OBJECT_ID('tempdb..#LoadedAsOther') IS NOT NULL DROP TABLE #LoadedAsOther;
SELECT g.GroupKey, g.AccountNumber, UPRID = MIN(x.UPRID)
INTO #LoadedAsOther
FROM #ParentGroup g
INNER JOIN #Stage s ON s.GroupKey = g.GroupKey AND s.IsValid = 1
LEFT JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = s.SourceSystem
    AND x.IdentifierType = N'SOURCE_RECORD_ID' AND x.IdentifierValue = s.SourceRecordID
WHERE g.PathType = N'PROPERTY'
  AND NOT EXISTS (SELECT 1 FROM #ParentSkip p WHERE p.GroupKey = g.GroupKey)
GROUP BY g.GroupKey, g.AccountNumber
HAVING COUNT(*) = COUNT(x.UPRID);
DECLARE @TypeChangeReview INT = (SELECT COUNT(*) FROM #LoadedAsOther);
INSERT INTO dbo.UPRMATCHREVIEW_Q
    (UPRID, IncomingSourceSystem, SDAT_NormalizedIncomingAddress, MA_NormalizedIncomingAddress,
     SDAT_AccountNumber, MA_Account, ReasonForNoMatch, ProcessingTimestamp, ReviewStatus, Decision)

OUTPUT N'UPRMATCHREVIEW_Q',inserted.[UPRID],inserted.[UPRMatchReviewID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN inserted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN inserted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN inserted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN inserted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN inserted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN inserted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN inserted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN inserted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN inserted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN inserted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN inserted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN inserted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN inserted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT o.UPRID, N'ADDRESS_MASTER', N'', N'', NULL, LEFT(o.AccountNumber, 30), N'AMBIGUOUS_CANDIDATES', @Now, N'PENDING_REVIEW',
    N'Source records are already loaded under a different parent type; review before changing the hierarchy.'
FROM #LoadedAsOther o
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPRMATCHREVIEW_Q q WHERE q.UPRID = o.UPRID
    AND q.Decision = N'Source records are already loaded under a different parent type; review before changing the hierarchy.');
SET @ReviewInserted = @ReviewInserted + @@ROWCOUNT;
UPDATE s SET IsValid = 0, ReviewReason = N'AMBIGUOUS_CANDIDATES', CondoUnitNull = 0,
    ClassificationReason = N'Already loaded under a different parent type; existing records need review first'
FROM #Stage s INNER JOIN #LoadedAsOther o ON o.GroupKey = s.GroupKey;
DELETE g FROM #ParentGroup g INNER JOIN #LoadedAsOther o ON o.GroupKey = g.GroupKey;
SET @ValidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 1);
SET @InvalidRows = (SELECT COUNT(*) FROM #Stage WHERE IsValid = 0);
/* LOADED_AS_OTHER_TYPE_END */

SET @ComplexGroups  = (SELECT COUNT(*) FROM #ParentGroup WHERE PathType = N'COMPLEX');
SET @PropertyGroups = (SELECT COUNT(*) FROM #ParentGroup WHERE PathType = N'PROPERTY');
SET @CondoGroups    = (SELECT COUNT(*) FROM #ParentGroup WHERE PathType = N'CONDO');
SET @ParentSkipped  = (SELECT COUNT(*) FROM #ParentSkip);
PRINT N'Step 6 complete - Groups COMPLEX=' + CONVERT(NVARCHAR(20), @ComplexGroups)
    + N' PROPERTY=' + CONVERT(NVARCHAR(20), @PropertyGroups)
    + N' CONDO=' + CONVERT(NVARCHAR(20), @CondoGroups)
    + N' skip-existing=' + CONVERT(NVARCHAR(20), @ParentSkipped);

/* ============================================================================
   7. INSERT parent UPRs + entity tables
   ============================================================================ */
PRINT N'Step 7: Insert parent UPR + COMPLEX/PROPERTY/CONDO...';

IF OBJECT_ID('tempdb..#ParentMap') IS NOT NULL DROP TABLE #ParentMap;
CREATE TABLE #ParentMap (
    AuditNewValue NVARCHAR(MAX) NULL,
    GroupKey NVARCHAR(450) NOT NULL PRIMARY KEY,
    UPRID BIGINT NOT NULL,
    PathType VARCHAR(20) NOT NULL,
    AccountNumber VARCHAR(50) NULL,
    PropertyType NVARCHAR(6) NULL,
    OwnerName NVARCHAR(200) NULL,
    CommunityName VARCHAR(200) NULL,
    ParcelID NVARCHAR(50) NULL
);

/* Reuse existing parents */
INSERT INTO #ParentMap (GroupKey, UPRID, PathType, AccountNumber, PropertyType, OwnerName, CommunityName, ParcelID)
SELECT g.GroupKey, p.ExistingUPRID, g.PathType, g.AccountNumber, g.PropertyType, g.OwnerName, g.CommunityName, g.ParcelID
FROM #ParentGroup g
INNER JOIN #ParentSkip p ON p.GroupKey = g.GroupKey;

/* New parents via MERGE...OUTPUT (source columns available) */
MERGE dbo.UPR AS t
USING (
    SELECT g.*
    FROM #ParentGroup g
    WHERE NOT EXISTS (SELECT 1 FROM #ParentSkip p WHERE p.GroupKey = g.GroupKey)
) AS s
ON 1 = 0
WHEN NOT MATCHED THEN
    INSERT (ParentUPRID, EntityTypeID, AccountNumber, StatusCode, DeletedInd,
            CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
    VALUES (NULL, s.EntityTypeID, s.AccountNumber, N'ACTIVE', 0, @NowUtc, @AuditUser, @AuditUser, @NowUtc)
OUTPUT
    s.GroupKey,
    inserted.UPRID,
    s.PathType,
    s.AccountNumber,
    s.PropertyType,
    s.OwnerName,
    s.CommunityName,
    s.ParcelID,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN inserted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN inserted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #ParentMap (GroupKey, UPRID, PathType, AccountNumber, PropertyType, OwnerName, CommunityName, ParcelID, AuditNewValue);
SET @AuditDmlRows=@@ROWCOUNT;
INSERT #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT N'UPR',m.UPRID,m.UPRID,'INSERT',NULL,m.AuditNewValue
FROM #ParentMap m WHERE m.AuditNewValue IS NOT NULL;


SET @ParentInserted = (
    SELECT COUNT(*) FROM #ParentMap pm
    WHERE NOT EXISTS (SELECT 1 FROM #ParentSkip ps WHERE ps.GroupKey = pm.GroupKey)
);

INSERT INTO dbo.COMPLEX (UPRID, CommunityName, PropertyTypeID, StatusCode,
    CreationDate, DeletedInd, CreationUserID, LastUpdateUserID, LastUpdateDate)

OUTPUT N'COMPLEX',inserted.[UPRID],inserted.[ComplexID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'ComplexID = ' + CASE WHEN inserted.[ComplexID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ComplexID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CommunityName = ' + CASE WHEN inserted.[CommunityName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CommunityName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN inserted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    pm.UPRID,
    pm.CommunityName,
    pt.PropertyTypeID,
    N'ACTIVE',
    @NowUtc, 0, @AuditUser, @AuditUser, @NowUtc
FROM #ParentMap pm
LEFT JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeCode = ISNULL(pm.PropertyType, N'MULTI')
WHERE pm.PathType = N'COMPLEX'
  AND NOT EXISTS (SELECT 1 FROM dbo.COMPLEX c WHERE c.UPRID = pm.UPRID);
SET @ComplexInserted = @@ROWCOUNT;

INSERT INTO dbo.PROPERTY (UPRID, PropertyTypeID, PropertyName, OwnerName, Parcel, StatusCode, CondoUnitInd,
    CreationDate, DeletedInd, CreationUserID, LastUpdateUserID, LastUpdateDate)

OUTPUT N'PROPERTY',inserted.[UPRID],inserted.[PropertyID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'PropertyID = ' + CASE WHEN inserted.[PropertyID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN inserted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN inserted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN inserted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Parcel = ' + CASE WHEN inserted.[Parcel] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Parcel],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CondoUnitInd = ' + CASE WHEN inserted.[CondoUnitInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CondoUnitInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    pm.UPRID,
    COALESCE(pt.PropertyTypeID, (SELECT TOP 1 PropertyTypeID FROM dbo.REF_PROPERTYTYPE WHERE PropertyTypeCode = N'UNKNWN')),
    NULL,   /* MA/SDAT carry no property name - address lives in ADDRESS, owner in OwnerName */
    pm.OwnerName,
    LEFT(pm.ParcelID, 20),
    N'ACTIVE',
    CONVERT(BIT, g.CondoUnitInd),
    @NowUtc, 0, @AuditUser, @AuditUser, @NowUtc
FROM #ParentMap pm
INNER JOIN #ParentGroup g ON g.GroupKey = pm.GroupKey
LEFT JOIN dbo.REF_PROPERTYTYPE pt ON pt.PropertyTypeCode = ISNULL(pm.PropertyType, N'UNKNWN')
WHERE pm.PathType = N'PROPERTY'
  AND NOT EXISTS (SELECT 1 FROM dbo.PROPERTY p WHERE p.UPRID = pm.UPRID);
SET @PropertyInserted = @@ROWCOUNT;

/* R16: keep the flag in step with the incoming records (set, or cleared when MA now
   has the account). Properties of other accounts are not touched. R19: a Property
   whose SDAT record now takes its type from the MA record at the same address gets
   that type, only when its type is UNKNWN (a known type is never overwritten). */
UPDATE p SET CondoUnitInd = f.Flag,
    PropertyTypeID = CASE WHEN f.MATypeID IS NOT NULL AND cur.PropertyTypeCode = N'UNKNWN'
        THEN f.MATypeID ELSE p.PropertyTypeID END,
    LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'PROPERTY',inserted.[UPRID],inserted.[PropertyID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'PropertyID = ' + CASE WHEN deleted.[PropertyID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN deleted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN deleted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN deleted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Parcel = ' + CASE WHEN deleted.[Parcel] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Parcel],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CondoUnitInd = ' + CASE WHEN deleted.[CondoUnitInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CondoUnitInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'PropertyID = ' + CASE WHEN inserted.[PropertyID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN inserted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN inserted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN inserted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Parcel = ' + CASE WHEN inserted.[Parcel] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Parcel],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CondoUnitInd = ' + CASE WHEN inserted.[CondoUnitInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CondoUnitInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.PROPERTY p
INNER JOIN (
    SELECT pm.UPRID, Flag = CONVERT(BIT, MAX(g.CondoUnitInd)),
        MATypeID = MAX(CASE WHEN g.TypeFromMAAddress = 1 AND g.PropertyType <> N'UNKNWN' THEN gt.PropertyTypeID END)
    FROM #ParentMap pm INNER JOIN #ParentGroup g ON g.GroupKey = pm.GroupKey
    LEFT JOIN dbo.REF_PROPERTYTYPE gt ON gt.PropertyTypeCode = g.PropertyType
    WHERE pm.PathType = N'PROPERTY' GROUP BY pm.UPRID
) f ON f.UPRID = p.UPRID
LEFT JOIN dbo.REF_PROPERTYTYPE cur ON cur.PropertyTypeID = p.PropertyTypeID
WHERE ISNULL(p.CondoUnitInd, 0) <> f.Flag
   OR (f.MATypeID IS NOT NULL AND cur.PropertyTypeCode = N'UNKNWN' AND f.MATypeID <> p.PropertyTypeID);
DECLARE @CondoFlagChanged INT = @@ROWCOUNT;

INSERT INTO dbo.CONDO (UPRID, OwnerName, StatusCode,
    CreationDate, DeletedInd, CreationUserID, LastUpdateUserID, LastUpdateDate)

OUTPUT N'CONDO',inserted.[UPRID],inserted.[CondoID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'CondoID = ' + CASE WHEN inserted.[CondoID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CondoID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnerName = ' + CASE WHEN inserted.[OwnerName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnerName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    pm.UPRID,
    pm.OwnerName,
    N'ACTIVE',
    @NowUtc, 0, @AuditUser, @AuditUser, @NowUtc
FROM #ParentMap pm
WHERE pm.PathType = N'CONDO'
  AND NOT EXISTS (SELECT 1 FROM dbo.CONDO c WHERE c.UPRID = pm.UPRID);
SET @CondoInserted = @@ROWCOUNT;

PRINT N'Step 7 complete - new parents=' + CONVERT(NVARCHAR(20), @ParentInserted)
    + N' COMPLEX=' + CONVERT(NVARCHAR(20), @ComplexInserted)
    + N' PROPERTY=' + CONVERT(NVARCHAR(20), @PropertyInserted)
    + N' CONDO=' + CONVERT(NVARCHAR(20), @CondoInserted);

/* ============================================================================
   8. Buildings (distinct address per group) + ADDRESS + UPR_ADDRESS
   ============================================================================ */
PRINT N'Step 8: Insert Building UPRs, BUILDING, ADDRESS, UPR_ADDRESS...';

/* September 17 existing-data repair: only one blank MA + one blank SDAT
   record at the same account/address, each source-linked to an otherwise
   unmodified blank Unit. Preserve the MA Unit/Building and both source links.
   Anything ambiguous or manually enriched remains untouched for review. */
IF OBJECT_ID('tempdb..#OverlapPairs') IS NOT NULL DROP TABLE #OverlapPairs;
SELECT GroupKey, NormalizedFullAddress,
    MAStageKey = MAX(CASE WHEN SourceSystem = N'ADDRESS_MASTER' THEN StageKey END),
    SDStageKey = MAX(CASE WHEN SourceSystem = N'KDAT' THEN StageKey END)
INTO #OverlapPairs FROM #Stage
WHERE IsValid = 1
GROUP BY GroupKey, NormalizedFullAddress
HAVING COUNT(*) = 2
   AND SUM(CASE WHEN SourceSystem = N'ADDRESS_MASTER' THEN 1 ELSE 0 END) = 1
   AND SUM(CASE WHEN SourceSystem = N'KDAT' THEN 1 ELSE 0 END) = 1
   AND MAX(COALESCE(UnitNumber, CondoUnit)) IS NULL
   /* R17: an SDAT row of another account placed at a C Number Building by street
      address is not the MA row's pair; it keeps its own blank Unit (Step 9). */
   AND MAX(CONVERT(INT, IsAddressMatchedUnit)) = 0;

IF OBJECT_ID('tempdb..#OverlapRepair') IS NOT NULL DROP TABLE #OverlapRepair;
SELECT p.MAStageKey, p.SDStageKey, KeepUnit = mu.UPRID, DropUnit = su.UPRID,
    KeepBuilding = mb.UPRID, DropBuilding = sb.UPRID,
    KeepBuildingID = mb.BuildingID, DropBuildingID = sb.BuildingID
INTO #OverlapRepair
FROM #OverlapPairs p
JOIN #Stage ma ON ma.StageKey = p.MAStageKey
JOIN #Stage sd ON sd.StageKey = p.SDStageKey
JOIN #ParentMap pm ON pm.GroupKey = p.GroupKey
JOIN dbo.EXTERNAL_IDENTIFIER_XREF mx ON mx.SourceSystem = ma.SourceSystem
    AND mx.IdentifierType = N'SOURCE_RECORD_ID' AND mx.IdentifierValue = ma.SourceRecordID
JOIN dbo.EXTERNAL_IDENTIFIER_XREF sx ON sx.SourceSystem = sd.SourceSystem
    AND sx.IdentifierType = N'SOURCE_RECORD_ID' AND sx.IdentifierValue = sd.SourceRecordID
JOIN dbo.UNIT mu ON mu.UPRID = mx.UPRID
JOIN dbo.UNIT su ON su.UPRID = sx.UPRID AND su.UPRID <> mu.UPRID
JOIN dbo.UPR mup ON mup.UPRID = mu.UPRID
JOIN dbo.UPR sup ON sup.UPRID = su.UPRID
/* A Unit's Building is its parent UPR (UNIT has no BuildingID). */
JOIN dbo.BUILDING mb ON mb.UPRID = mup.ParentUPRID
JOIN dbo.BUILDING sb ON sb.UPRID = sup.ParentUPRID
JOIN dbo.UPR mbp ON mbp.UPRID = mb.UPRID AND mbp.ParentUPRID = pm.UPRID
JOIN dbo.UPR sbp ON sbp.UPRID = sb.UPRID AND sbp.ParentUPRID = pm.UPRID
WHERE (mu.UnitNumber IS NULL OR mu.UnitNumber = N'N/A')
  AND (su.UnitNumber IS NULL OR su.UnitNumber = N'N/A')
  AND sup.ParentUPRID = sb.UPRID
  AND mup.ParentUPRID = mb.UPRID
  AND sup.AccountNumber IS NULL AND sup.StatusCode = N'ACTIVE'
  AND sup.EntityTypeID = @EtUnit AND mup.EntityTypeID = @EtUnit
  AND sbp.EntityTypeID = @EtBuilding AND mbp.EntityTypeID = @EtBuilding
  AND su.StatusCode = N'ACTIVE' AND (su.LastUpdateDate IS NULL OR su.LastUpdateDate <= su.CreationDate)
  AND su.UnitTypeCode IS NULL AND su.FloorNumber IS NULL AND su.BedroomCount IS NULL
  AND su.BathroomCount IS NULL AND su.HasLegalIdentity IS NULL
  AND NOT EXISTS (SELECT 1 FROM dbo.UPR child WHERE child.ParentUPRID = su.UPRID)
  AND NOT EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x WHERE x.UPRID = su.UPRID AND x.ExternalIdentifierID <> sx.ExternalIdentifierID)
  AND NOT EXISTS (SELECT 1 FROM dbo.UPR_CONTACT d JOIN dbo.UPR_CONTACT k
      ON k.UPRID = mu.UPRID AND k.ContactID = d.ContactID AND k.RoleTypeID = d.RoleTypeID
      WHERE d.UPRID = su.UPRID AND EXISTS (SELECT d.EffectiveDate, d.EndDate EXCEPT SELECT k.EffectiveDate, k.EndDate))
  AND EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS ua JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID
      WHERE ua.UPRID = mb.UPRID AND ua.PrimaryInd = 1 AND a.NormalizedAddress = p.NormalizedFullAddress)
  AND EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS ua JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID
      WHERE ua.UPRID = sb.UPRID AND ua.PrimaryInd = 1
        AND dbo.fn_UPR_NormalizeFullAddressLine(a.StreetNumber + N' ' + a.StreetName + N' ' + ISNULL(a.StreetType,N''), a.City, a.ZipCode) = p.NormalizedFullAddress)
  AND (mb.UPRID = sb.UPRID OR (
      sb.BuildingName IS NULL AND (sb.LastUpdateDate IS NULL OR sb.LastUpdateDate <= sb.CreationDate) AND sb.StatusCode = N'ACTIVE'
      AND sbp.AccountNumber IS NULL AND sbp.StatusCode = N'ACTIVE'
      AND (sb.YearBuilt IS NULL OR mb.YearBuilt IS NULL OR sb.YearBuilt = mb.YearBuilt)
      AND NOT EXISTS (SELECT 1 FROM dbo.UPR other WHERE other.ParentUPRID = sb.UPRID AND other.EntityTypeID = @EtUnit AND other.UPRID <> su.UPRID)
      AND NOT EXISTS (SELECT 1 FROM dbo.UPR child WHERE child.ParentUPRID = sb.UPRID AND child.UPRID <> su.UPRID)
      AND NOT EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x WHERE x.UPRID = sb.UPRID)
      AND NOT EXISTS (SELECT 1 FROM dbo.UPR_CONTACT d JOIN dbo.UPR_CONTACT k
          ON k.UPRID = mb.UPRID AND k.ContactID = d.ContactID AND k.RoleTypeID = d.RoleTypeID
          WHERE d.UPRID = sb.UPRID AND EXISTS (SELECT d.EffectiveDate, d.EndDate EXCEPT SELECT k.EffectiveDate, k.EndDate))
  ));
/* A source Unit shared with another candidate makes the entire match unsafe. */
DELETE r FROM #OverlapRepair r WHERE EXISTS (SELECT 1 FROM #OverlapRepair other
    WHERE other.MAStageKey <> r.MAStageKey
      AND (other.DropUnit IN (r.DropUnit,r.KeepUnit) OR other.KeepUnit IN (r.DropUnit,r.KeepUnit)));

/* R16: a Condo converted to a Property (flagged, or R19: no unit number / type
   from MA) has no blank Unit; its source links move to the Property root, as on a
   first load. */
IF OBJECT_ID('tempdb..#BlankUnit') IS NOT NULL DROP TABLE #BlankUnit;
SELECT KeepUnit = c.UPRID, DropUnit = un.UPRID, BuildingUPRID = b.UPRID, b.BuildingID
INTO #BlankUnit
FROM #Reclassify c
INNER JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = c.UPRID
INNER JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID
INNER JOIN dbo.UPR uu ON uu.UPRID = un.UPRID
INNER JOIN dbo.BUILDING b ON b.UPRID = uu.ParentUPRID
WHERE c.IsSafe = 1 AND c.Direction = 'TO_PROPERTY';
DELETE r FROM #OverlapRepair r WHERE EXISTS (SELECT 1 FROM #BlankUnit n WHERE n.DropUnit IN (r.DropUnit, r.KeepUnit));
INSERT #OverlapRepair (KeepUnit, DropUnit, KeepBuilding, DropBuilding, KeepBuildingID, DropBuildingID)
SELECT KeepUnit, DropUnit, BuildingUPRID, BuildingUPRID, BuildingID, BuildingID FROM #BlankUnit;

IF OBJECT_ID('tempdb..#MergeUPR') IS NOT NULL DROP TABLE #MergeUPR;
CREATE TABLE #MergeUPR (OldUPRID BIGINT NOT NULL PRIMARY KEY, NewUPRID BIGINT NOT NULL);
INSERT INTO #MergeUPR (OldUPRID, NewUPRID) SELECT DropUnit, KeepUnit FROM #OverlapRepair;
INSERT INTO #MergeUPR (OldUPRID, NewUPRID)
SELECT DISTINCT DropBuilding, KeepBuilding FROM #OverlapRepair WHERE DropBuilding <> KeepBuilding;

/* Move links before removing the redundant nodes. Readable old/new audit events
   retain every removed row, including the donor Unit and Building IDs. */
DELETE x
OUTPUT N'EXTERNAL_IDENTIFIER_XREF',deleted.[UPRID],deleted.[ExternalIdentifierID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN deleted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN deleted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN deleted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN deleted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN #MergeUPR m ON m.OldUPRID = x.UPRID
WHERE x.IdentifierType <> N'SOURCE_RECORD_ID' AND EXISTS (
    SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF k
    LEFT JOIN #MergeUPR km ON km.OldUPRID = k.UPRID
    WHERE k.SourceSystem = x.SourceSystem AND k.IdentifierType = x.IdentifierType AND k.IdentifierValue = x.IdentifierValue
      AND (k.UPRID = m.NewUPRID OR (km.NewUPRID = m.NewUPRID AND k.ExternalIdentifierID < x.ExternalIdentifierID)));
UPDATE x SET UPRID = m.NewUPRID
OUTPUT N'EXTERNAL_IDENTIFIER_XREF',inserted.[UPRID],inserted.[ExternalIdentifierID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN deleted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN deleted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN deleted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN deleted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN inserted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN inserted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN inserted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN inserted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.EXTERNAL_IDENTIFIER_XREF x JOIN #MergeUPR m ON m.OldUPRID = x.UPRID;
DELETE d
OUTPUT N'UPR_CONTACT',deleted.[UPRID],deleted.[UPRContactID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRContactID = ' + CASE WHEN deleted.[UPRContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactID = ' + CASE WHEN deleted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeID = ' + CASE WHEN deleted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_CONTACT d JOIN #MergeUPR m ON m.OldUPRID = d.UPRID
WHERE EXISTS (SELECT 1 FROM dbo.UPR_CONTACT k WHERE k.UPRID = m.NewUPRID AND k.ContactID = d.ContactID AND k.RoleTypeID = d.RoleTypeID);
UPDATE d SET UPRID = m.NewUPRID, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR_CONTACT',inserted.[UPRID],inserted.[UPRContactID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRContactID = ' + CASE WHEN deleted.[UPRContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactID = ' + CASE WHEN deleted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeID = ' + CASE WHEN deleted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRContactID = ' + CASE WHEN inserted.[UPRContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeID = ' + CASE WHEN inserted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_CONTACT d JOIN #MergeUPR m ON m.OldUPRID = d.UPRID;
/* Keep alternate source address links, but retain the survivor's primary. */
UPDATE d SET PrimaryInd = 0, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR_ADDRESS',inserted.[UPRID],inserted.[UPRAddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN deleted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN deleted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN deleted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN inserted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN inserted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_ADDRESS d JOIN #MergeUPR m ON m.OldUPRID = d.UPRID
WHERE d.PrimaryInd = 1 AND EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS k WHERE k.UPRID = m.NewUPRID AND k.PrimaryInd = 1);
DELETE d
OUTPUT N'UPR_ADDRESS',deleted.[UPRID],deleted.[UPRAddressID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN deleted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN deleted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN deleted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_ADDRESS d JOIN #MergeUPR m ON m.OldUPRID = d.UPRID
WHERE EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS k WHERE k.UPRID = m.NewUPRID
    AND k.AddressID = d.AddressID AND k.AddressRoleID = d.AddressRoleID
    AND NOT EXISTS (SELECT d.EffectiveDate, d.EndDate EXCEPT SELECT k.EffectiveDate, k.EndDate));
UPDATE d SET UPRID = m.NewUPRID, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR_ADDRESS',inserted.[UPRID],inserted.[UPRAddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN deleted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN deleted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN deleted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN inserted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN inserted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_ADDRESS d JOIN #MergeUPR m ON m.OldUPRID = d.UPRID;
UPDATE h SET UPRID = m.NewUPRID
OUTPUT N'UPRSTATUSHISTORY',inserted.[UPRID],inserted.[UPRStatusHistoryID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRStatusHistoryID = ' + CASE WHEN deleted.[UPRStatusHistoryID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRStatusHistoryID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDATAccountNumber = ' + CASE WHEN deleted.[SDATAccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SDATAccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CNumber = ' + CASE WHEN deleted.[CNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OldStatusCode = ' + CASE WHEN deleted.[OldStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OldStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NewStatusCode = ' + CASE WHEN deleted.[NewStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[NewStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeReason = ' + CASE WHEN deleted.[ChangeReason] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ChangeReason],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParcelID = ' + CASE WHEN deleted.[ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN deleted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Owner = ' + CASE WHEN deleted.[Owner] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Owner],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN deleted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN deleted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN deleted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN deleted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN deleted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN deleted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN deleted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeSource = ' + CASE WHEN deleted.[ChangeSource] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ChangeSource],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UpdatedBy = ' + CASE WHEN deleted.[UpdatedBy] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UpdatedBy],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdated = ' + CASE WHEN deleted.[LastUpdated] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdated],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Notes = ' + CASE WHEN deleted.[Notes] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Notes],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LevelInd = ' + CASE WHEN deleted.[LevelInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LevelInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingID = ' + CASE WHEN deleted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN deleted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitType = ' + CASE WHEN deleted.[UnitType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipStartDate = ' + CASE WHEN deleted.[OwnershipStartDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnershipStartDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipEndDate = ' + CASE WHEN deleted.[OwnershipEndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnershipEndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN deleted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN deleted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress1 = ' + CASE WHEN deleted.[MaillingAddress1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MaillingAddress1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress2 = ' + CASE WHEN deleted.[MaillingAddress2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MaillingAddress2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRStatusHistoryID = ' + CASE WHEN inserted.[UPRStatusHistoryID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRStatusHistoryID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDATAccountNumber = ' + CASE WHEN inserted.[SDATAccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDATAccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CNumber = ' + CASE WHEN inserted.[CNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OldStatusCode = ' + CASE WHEN inserted.[OldStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OldStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NewStatusCode = ' + CASE WHEN inserted.[NewStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NewStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeReason = ' + CASE WHEN inserted.[ChangeReason] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ChangeReason],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParcelID = ' + CASE WHEN inserted.[ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN inserted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Owner = ' + CASE WHEN inserted.[Owner] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Owner],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN inserted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeSource = ' + CASE WHEN inserted.[ChangeSource] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ChangeSource],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UpdatedBy = ' + CASE WHEN inserted.[UpdatedBy] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UpdatedBy],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdated = ' + CASE WHEN inserted.[LastUpdated] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdated],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Notes = ' + CASE WHEN inserted.[Notes] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Notes],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LevelInd = ' + CASE WHEN inserted.[LevelInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LevelInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingID = ' + CASE WHEN inserted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN inserted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitType = ' + CASE WHEN inserted.[UnitType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipStartDate = ' + CASE WHEN inserted.[OwnershipStartDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnershipStartDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipEndDate = ' + CASE WHEN inserted.[OwnershipEndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnershipEndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN inserted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN inserted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress1 = ' + CASE WHEN inserted.[MaillingAddress1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MaillingAddress1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress2 = ' + CASE WHEN inserted.[MaillingAddress2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MaillingAddress2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPRSTATUSHISTORY h JOIN #MergeUPR m ON m.OldUPRID = h.UPRID;
UPDATE h SET BuildingID = r.KeepBuildingID
OUTPUT N'UPRSTATUSHISTORY',inserted.[UPRID],inserted.[UPRStatusHistoryID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRStatusHistoryID = ' + CASE WHEN deleted.[UPRStatusHistoryID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRStatusHistoryID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDATAccountNumber = ' + CASE WHEN deleted.[SDATAccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SDATAccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CNumber = ' + CASE WHEN deleted.[CNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OldStatusCode = ' + CASE WHEN deleted.[OldStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OldStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NewStatusCode = ' + CASE WHEN deleted.[NewStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[NewStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeReason = ' + CASE WHEN deleted.[ChangeReason] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ChangeReason],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParcelID = ' + CASE WHEN deleted.[ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN deleted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Owner = ' + CASE WHEN deleted.[Owner] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Owner],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN deleted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN deleted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN deleted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN deleted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN deleted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN deleted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN deleted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeSource = ' + CASE WHEN deleted.[ChangeSource] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ChangeSource],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UpdatedBy = ' + CASE WHEN deleted.[UpdatedBy] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UpdatedBy],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdated = ' + CASE WHEN deleted.[LastUpdated] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdated],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Notes = ' + CASE WHEN deleted.[Notes] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Notes],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LevelInd = ' + CASE WHEN deleted.[LevelInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LevelInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingID = ' + CASE WHEN deleted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN deleted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitType = ' + CASE WHEN deleted.[UnitType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipStartDate = ' + CASE WHEN deleted.[OwnershipStartDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnershipStartDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipEndDate = ' + CASE WHEN deleted.[OwnershipEndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OwnershipEndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN deleted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN deleted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress1 = ' + CASE WHEN deleted.[MaillingAddress1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MaillingAddress1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress2 = ' + CASE WHEN deleted.[MaillingAddress2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MaillingAddress2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRStatusHistoryID = ' + CASE WHEN inserted.[UPRStatusHistoryID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRStatusHistoryID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDATAccountNumber = ' + CASE WHEN inserted.[SDATAccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDATAccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CNumber = ' + CASE WHEN inserted.[CNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OldStatusCode = ' + CASE WHEN inserted.[OldStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OldStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NewStatusCode = ' + CASE WHEN inserted.[NewStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NewStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeReason = ' + CASE WHEN inserted.[ChangeReason] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ChangeReason],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParcelID = ' + CASE WHEN inserted.[ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN inserted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Owner = ' + CASE WHEN inserted.[Owner] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Owner],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN inserted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeSource = ' + CASE WHEN inserted.[ChangeSource] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ChangeSource],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UpdatedBy = ' + CASE WHEN inserted.[UpdatedBy] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UpdatedBy],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdated = ' + CASE WHEN inserted.[LastUpdated] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdated],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Notes = ' + CASE WHEN inserted.[Notes] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Notes],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LevelInd = ' + CASE WHEN inserted.[LevelInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LevelInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingID = ' + CASE WHEN inserted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN inserted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitType = ' + CASE WHEN inserted.[UnitType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipStartDate = ' + CASE WHEN inserted.[OwnershipStartDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnershipStartDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipEndDate = ' + CASE WHEN inserted.[OwnershipEndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnershipEndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN inserted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN inserted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress1 = ' + CASE WHEN inserted.[MaillingAddress1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MaillingAddress1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress2 = ' + CASE WHEN inserted.[MaillingAddress2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MaillingAddress2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPRSTATUSHISTORY h
JOIN #OverlapRepair r ON r.DropBuildingID = h.BuildingID WHERE r.DropBuildingID <> r.KeepBuildingID;
UPDATE q SET UPRID = m.NewUPRID
OUTPUT N'UPRMATCHREVIEW_Q',inserted.[UPRID],inserted.[UPRMatchReviewID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN deleted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN deleted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN deleted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN deleted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN deleted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN deleted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN deleted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN deleted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN deleted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN deleted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN deleted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN deleted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN deleted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN inserted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN inserted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN inserted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN inserted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN inserted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN inserted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN inserted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN inserted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN inserted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN inserted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN inserted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN inserted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN inserted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPRMATCHREVIEW_Q q JOIN #MergeUPR m ON m.OldUPRID = q.UPRID;
UPDATE b SET YearBuilt = donor.YearBuilt, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'BUILDING',inserted.[UPRID],inserted.[BuildingID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'BuildingID = ' + CASE WHEN deleted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingName = ' + CASE WHEN deleted.[BuildingName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YearBuilt = ' + CASE WHEN deleted.[YearBuilt] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[YearBuilt],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'BuildingID = ' + CASE WHEN inserted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingName = ' + CASE WHEN inserted.[BuildingName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YearBuilt = ' + CASE WHEN inserted.[YearBuilt] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YearBuilt],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.BUILDING b
JOIN #OverlapRepair r ON r.KeepBuildingID = b.BuildingID
JOIN dbo.BUILDING donor ON donor.BuildingID = r.DropBuildingID
WHERE b.YearBuilt IS NULL AND donor.YearBuilt IS NOT NULL;
DELETE c
OUTPUT N'UPR_CLOSURE',deleted.[DescendantUPRID],deleted.[DescendantUPRID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'Level = ' + CASE WHEN deleted.[Level] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Level],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AncestorUPRID = ' + CASE WHEN deleted.[AncestorUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AncestorUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DescendantUPRID = ' + CASE WHEN deleted.[DescendantUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DescendantUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_CLOSURE c WHERE EXISTS (SELECT 1 FROM #MergeUPR m WHERE m.OldUPRID IN (c.AncestorUPRID,c.DescendantUPRID));
DELETE u
OUTPUT N'UNIT',deleted.[UPRID],deleted.[UnitID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'UnitID = ' + CASE WHEN deleted.[UnitID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN deleted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitTypeCode = ' + CASE WHEN deleted.[UnitTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UnitTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FloorNumber = ' + CASE WHEN deleted.[FloorNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[FloorNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BedroomCount = ' + CASE WHEN deleted.[BedroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BedroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BathroomCount = ' + CASE WHEN deleted.[BathroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BathroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'HasLegalIdentity = ' + CASE WHEN deleted.[HasLegalIdentity] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[HasLegalIdentity],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UNIT u JOIN #OverlapRepair r ON r.DropUnit = u.UPRID;
DELETE u
OUTPUT N'UPR',deleted.[UPRID],deleted.[UPRID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN deleted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN deleted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN deleted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR u JOIN #OverlapRepair r ON r.DropUnit = u.UPRID;
DELETE b
OUTPUT N'BUILDING',deleted.[UPRID],deleted.[BuildingID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'BuildingID = ' + CASE WHEN deleted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingName = ' + CASE WHEN deleted.[BuildingName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YearBuilt = ' + CASE WHEN deleted.[YearBuilt] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[YearBuilt],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.BUILDING b JOIN #OverlapRepair r ON r.DropBuilding = b.UPRID WHERE r.DropBuilding <> r.KeepBuilding;
DELETE u
OUTPUT N'UPR',deleted.[UPRID],deleted.[UPRID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN deleted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN deleted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN deleted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR u JOIN #MergeUPR m ON m.OldUPRID = u.UPRID;

/* R16: the pairs are collected first with hash joins; joined row by row inside the
   INSERT below, a rerun on a large database did not finish. Same rows. */
IF OBJECT_ID('tempdb..#OverlapUnsafe') IS NOT NULL DROP TABLE #OverlapUnsafe;
SELECT p.MAStageKey, p.SDStageKey, SDUPRID = sx.UPRID
INTO #OverlapUnsafe
FROM #OverlapPairs p JOIN #Stage ma ON ma.StageKey = p.MAStageKey JOIN #Stage sd ON sd.StageKey = p.SDStageKey
JOIN dbo.EXTERNAL_IDENTIFIER_XREF mx ON mx.SourceSystem = ma.SourceSystem AND mx.IdentifierType = N'SOURCE_RECORD_ID' AND mx.IdentifierValue = ma.SourceRecordID
JOIN dbo.EXTERNAL_IDENTIFIER_XREF sx ON sx.SourceSystem = sd.SourceSystem AND sx.IdentifierType = N'SOURCE_RECORD_ID' AND sx.IdentifierValue = sd.SourceRecordID
WHERE mx.UPRID <> sx.UPRID
OPTION (HASH JOIN);

/* When a potential old pair cannot be repaired safely, do not silently remap
   its source identifier. Retain both records and show a repeatable review. */
INSERT INTO dbo.UPRMATCHREVIEW_Q
    (UPRID, IncomingSourceSystem, SDAT_NormalizedIncomingAddress, MA_NormalizedIncomingAddress,
     SDAT_AccountNumber, MA_Account, ReasonForNoMatch, ProcessingTimestamp, ReviewStatus, Decision)

OUTPUT N'UPRMATCHREVIEW_Q',inserted.[UPRID],inserted.[UPRMatchReviewID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRMatchReviewID = ' + CASE WHEN inserted.[UPRMatchReviewID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRMatchReviewID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IncomingSourceSystem = ' + CASE WHEN inserted.[IncomingSourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IncomingSourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_NormalizedIncomingAddress = ' + CASE WHEN inserted.[SDAT_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_NormalizedIncomingAddress = ' + CASE WHEN inserted.[MA_NormalizedIncomingAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_NormalizedIncomingAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_ParcelID = ' + CASE WHEN inserted.[SDAT_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_ParcelID = ' + CASE WHEN inserted.[MA_ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDAT_AccountNumber = ' + CASE WHEN inserted.[SDAT_AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDAT_AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MA_Account = ' + CASE WHEN inserted.[MA_Account] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MA_Account],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReasonForNoMatch = ' + CASE WHEN inserted.[ReasonForNoMatch] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReasonForNoMatch],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ProcessingTimestamp = ' + CASE WHEN inserted.[ProcessingTimestamp] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ProcessingTimestamp],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Reviewer = ' + CASE WHEN inserted.[Reviewer] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Reviewer],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ReviewStatus = ' + CASE WHEN inserted.[ReviewStatus] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ReviewStatus],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Decision = ' + CASE WHEN inserted.[Decision] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Decision],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT o.SDUPRID, N'KDAT', sd.NormalizedFullAddress, ma.NormalizedFullAddress,
    sd.AccountNumber, ma.AccountNumber, N'AMBIGUOUS_CANDIDATES', @Now, N'PENDING_REVIEW',
    N'MA/SDAT blank-unit overlap has existing records that cannot be safely merged; inspect source links and manually maintained values.'
FROM #OverlapUnsafe o JOIN #Stage ma ON ma.StageKey = o.MAStageKey JOIN #Stage sd ON sd.StageKey = o.SDStageKey
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPRMATCHREVIEW_Q q WHERE q.UPRID = o.SDUPRID AND q.Decision LIKE N'MA/SDAT blank-unit overlap%');
SET @ReviewInserted += @@ROWCOUNT;

/* Normalize the known BLV alias on source-linked existing addresses too,
   including an SDAT-only earlier load that is now joined by MA. */
UPDATE a SET StreetType = N'BLVD', NormalizedAddress = n.FullAddress, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'ADDRESS',CAST(NULL AS BIGINT),inserted.[AddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN deleted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN deleted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN deleted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN deleted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN deleted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN deleted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN deleted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN deleted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN deleted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN deleted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN deleted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN inserted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN inserted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN inserted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN inserted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN inserted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.ADDRESS a
CROSS APPLY (SELECT FullAddress = dbo.fn_UPR_NormalizeFullAddressLine(
    a.StreetNumber + N' ' + a.StreetName + N' BLVD', a.City, a.ZipCode)) n
WHERE a.StreetType = N'BLV'
  AND EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS ua
      JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = ua.UPRID AND x.IdentifierType = N'SOURCE_RECORD_ID'
      JOIN #Stage s ON s.SourceSystem = x.SourceSystem AND s.SourceRecordID = x.IdentifierValue
      WHERE ua.AddressID = a.AddressID AND s.IsValid = 1 AND s.NormalizedFullAddress = n.FullAddress);

IF OBJECT_ID('tempdb..#BuildingSrc') IS NOT NULL DROP TABLE #BuildingSrc;
SELECT
    /* Surrogate key - a text key of GroupKey+address can exceed the 900-byte
       index limit, so number the rows instead */
    BuildingKey = ROW_NUMBER() OVER (ORDER BY pm.UPRID, s.NormalizedFullAddress),
    s.GroupKey,
    ParentUPRID = pm.UPRID,
    PathType = pm.PathType,
    s.NormalizedFullAddress,
    /* Sequence is used only to recognize legacy generated names for repair. */
    BuildingSeq = ROW_NUMBER() OVER (PARTITION BY pm.UPRID ORDER BY s.NormalizedFullAddress),
    /* R11 consolidated rows (SourceFullAddress set) may spell City/ZIP
       differently; take the Building address from rows at the chosen address.
       Without consolidation every row qualifies, as before. */
    StreetNumber = COALESCE(MAX(CASE WHEN s.SourceFullAddress IS NULL THEN s.StreetNumber END), MAX(s.StreetNumber)),
    StreetName   = COALESCE(MAX(CASE WHEN s.SourceFullAddress IS NULL THEN s.StreetName END), MAX(s.StreetName)),
    StreetType   = COALESCE(MAX(CASE WHEN s.SourceFullAddress IS NULL THEN s.StreetType END), MAX(s.StreetType)),
    City         = COALESCE(MAX(CASE WHEN s.SourceFullAddress IS NULL THEN s.City END), MAX(s.City)),
    [State]      = COALESCE(MAX(CASE WHEN s.SourceFullAddress IS NULL THEN s.[State] END), MAX(s.[State])),
    ZipCode      = COALESCE(MAX(CASE WHEN s.SourceFullAddress IS NULL THEN s.ZipCode END), MAX(s.ZipCode)),
    YCoordinate  = CAST(NULL AS INT),
    XCoordinate  = CAST(NULL AS INT),
    LegacyMaxY   = MAX(s.YCoordinate),
    LegacyMaxX   = MAX(s.XCoordinate),
    /* CK_BUILDING_YearBuilt allows 1600..next year - sources carry 0 / 9999,
       so anything outside the range is stored as NULL instead of failing */
    YearBuilt    = MAX(CASE WHEN s.YearBuilt BETWEEN 1600 AND YEAR(DATEADD(YEAR, 1, SYSDATETIME()))
                            THEN s.YearBuilt END)
INTO #BuildingSrc
FROM #Stage s
INNER JOIN #ParentMap pm ON pm.GroupKey = s.GroupKey
WHERE s.IsValid = 1
  AND NULLIF(LTRIM(RTRIM(s.NormalizedFullAddress)), N'') IS NOT NULL
GROUP BY s.GroupKey, pm.UPRID, pm.PathType, s.NormalizedFullAddress;

/* A coordinate is a pair from ONE source row. Prefer a complete pair, then
   an incomplete pair without filling its missing component from another row.
   Use the lowest source ID for a stable representative of this address. */
UPDATE b SET XCoordinate = chosen.XCoordinate, YCoordinate = chosen.YCoordinate
FROM #BuildingSrc b
OUTER APPLY (
    SELECT TOP (1) s.XCoordinate, s.YCoordinate
    FROM #Stage s
    WHERE s.GroupKey = b.GroupKey AND s.NormalizedFullAddress = b.NormalizedFullAddress
      AND s.IsValid = 1 AND (s.XCoordinate IS NOT NULL OR s.YCoordinate IS NOT NULL)
    ORDER BY CASE WHEN s.XCoordinate IS NOT NULL AND s.YCoordinate IS NOT NULL THEN 0 ELSE 1 END,
        CASE s.SourceSystem WHEN N'ADDRESS_MASTER' THEN 0 ELSE 1 END,
        TRY_CONVERT(BIGINT, s.SourceRecordID), s.SourceRecordID, s.StageKey
) chosen;

IF OBJECT_ID('tempdb..#BuildingMap') IS NOT NULL DROP TABLE #BuildingMap;
CREATE TABLE #BuildingMap (
    AuditNewValue NVARCHAR(MAX) NULL,
    BuildingKey BIGINT NOT NULL PRIMARY KEY,
    GroupKey NVARCHAR(450) NOT NULL,
    BuildingUPRID BIGINT NOT NULL,
    NormalizedFullAddress NVARCHAR(300) NULL,
    PathType VARCHAR(20) NOT NULL
);

/* A source-matching Address link may already exist with PrimaryInd = 0.
   Restore its primary flag before looking for reusable Buildings. */
;WITH PrimaryBuildingAddress AS (
    SELECT u.UPRID, UPRAddressID = MIN(ua.UPRAddressID)
    FROM #BuildingSrc src
    INNER JOIN dbo.UPR u ON u.ParentUPRID = src.ParentUPRID AND u.EntityTypeID = @EtBuilding
    INNER JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = u.UPRID
    INNER JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID
        AND a.NormalizedAddress = src.NormalizedFullAddress
    WHERE NOT EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS p WHERE p.UPRID = u.UPRID AND p.PrimaryInd = 1)
    GROUP BY u.UPRID
)
UPDATE ua SET PrimaryInd = 1, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR_ADDRESS',inserted.[UPRID],inserted.[UPRAddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN deleted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN deleted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN deleted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN inserted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN inserted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.UPR_ADDRESS ua
INNER JOIN PrimaryBuildingAddress p ON p.UPRAddressID = ua.UPRAddressID;

/* Skip buildings already under parent with same normalized address.
   MIN() keeps one row per BuildingKey if an earlier run left duplicates. */
INSERT INTO #BuildingMap (BuildingKey, GroupKey, BuildingUPRID, NormalizedFullAddress, PathType)
SELECT b.BuildingKey, MIN(b.GroupKey), MIN(ua.UPRID), MIN(b.NormalizedFullAddress), MIN(b.PathType)
FROM #BuildingSrc b
INNER JOIN dbo.UPR u ON u.ParentUPRID = b.ParentUPRID AND u.EntityTypeID = @EtBuilding
INNER JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = u.UPRID AND ua.PrimaryInd = 1
INNER JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID AND a.NormalizedAddress = b.NormalizedFullAddress
GROUP BY b.BuildingKey;

/* An earlier load may have left a Building without an address. Reuse it only
   when both the source address and unaddressed Building are unambiguous. */
INSERT INTO #BuildingMap (BuildingKey, GroupKey, BuildingUPRID, NormalizedFullAddress, PathType)
SELECT b.BuildingKey, MIN(b.GroupKey), MIN(u.UPRID), MIN(b.NormalizedFullAddress), MIN(b.PathType)
FROM #BuildingSrc b
INNER JOIN dbo.UPR u ON u.ParentUPRID = b.ParentUPRID AND u.EntityTypeID = @EtBuilding
INNER JOIN dbo.BUILDING entity ON entity.UPRID = u.UPRID
WHERE NOT EXISTS (SELECT 1 FROM #BuildingMap m WHERE m.BuildingKey = b.BuildingKey)
  AND NOT EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS ua WHERE ua.UPRID = u.UPRID)
  AND NOT EXISTS (SELECT 1 FROM #BuildingSrc other WHERE other.ParentUPRID = b.ParentUPRID
                    AND other.BuildingKey <> b.BuildingKey)
GROUP BY b.BuildingKey
HAVING COUNT(*) = 1;

MERGE dbo.UPR AS t
USING (
    SELECT b.*
    FROM #BuildingSrc b
    WHERE NOT EXISTS (SELECT 1 FROM #BuildingMap m WHERE m.BuildingKey = b.BuildingKey)
) AS s
ON 1 = 0
WHEN NOT MATCHED THEN
    INSERT (ParentUPRID, EntityTypeID, AccountNumber, StatusCode, DeletedInd,
            CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
    VALUES (s.ParentUPRID, @EtBuilding, NULL, N'ACTIVE', 0, @NowUtc, @AuditUser, @AuditUser, @NowUtc)
OUTPUT s.BuildingKey, s.GroupKey, inserted.UPRID, s.NormalizedFullAddress, s.PathType,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN inserted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN inserted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #BuildingMap (BuildingKey, GroupKey, BuildingUPRID, NormalizedFullAddress, PathType, AuditNewValue);
SET @AuditDmlRows=@@ROWCOUNT;
INSERT #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT N'UPR',m.BuildingUPRID,m.BuildingUPRID,'INSERT',NULL,m.AuditNewValue
FROM #BuildingMap m WHERE m.AuditNewValue IS NOT NULL;


SET @BuildingInserted = @AuditDmlRows;

INSERT INTO dbo.BUILDING (UPRID, BuildingName, YearBuilt, StatusCode,
    DeletedInd, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'BUILDING',inserted.[UPRID],inserted.[BuildingID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'BuildingID = ' + CASE WHEN inserted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingName = ' + CASE WHEN inserted.[BuildingName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YearBuilt = ' + CASE WHEN inserted.[YearBuilt] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YearBuilt],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    bm.BuildingUPRID,
    NULL,   /* No BuildingName is supplied by the incoming tables. */
    b.YearBuilt,
    N'ACTIVE',
    0, @AuditUser, @NowUtc, @AuditUser, @NowUtc
FROM #BuildingMap bm
INNER JOIN #BuildingSrc b ON b.BuildingKey = bm.BuildingKey
WHERE NOT EXISTS (SELECT 1 FROM dbo.BUILDING x WHERE x.UPRID = bm.BuildingUPRID);

/* Clear the exact names generated by the previous loader for these groups. */
UPDATE target SET BuildingName = NULL, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'BUILDING',inserted.[UPRID],inserted.[BuildingID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'BuildingID = ' + CASE WHEN deleted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingName = ' + CASE WHEN deleted.[BuildingName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[BuildingName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YearBuilt = ' + CASE WHEN deleted.[YearBuilt] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[YearBuilt],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'BuildingID = ' + CASE WHEN inserted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingName = ' + CASE WHEN inserted.[BuildingName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YearBuilt = ' + CASE WHEN inserted.[YearBuilt] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YearBuilt],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.BUILDING target
INNER JOIN #BuildingMap bm ON bm.BuildingUPRID = target.UPRID
INNER JOIN #BuildingSrc src ON src.BuildingKey = bm.BuildingKey
WHERE target.BuildingName = CASE WHEN src.BuildingSeq <= 26
    THEN N'Building ' + CHAR(64 + CONVERT(INT, src.BuildingSeq))
    ELSE N'Building ' + CONVERT(NVARCHAR(20), src.BuildingSeq) END;

UPDATE target SET CommunityName = NULL, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'COMPLEX',inserted.[UPRID],inserted.[ComplexID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'ComplexID = ' + CASE WHEN deleted.[ComplexID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ComplexID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CommunityName = ' + CASE WHEN deleted.[CommunityName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CommunityName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN deleted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'ComplexID = ' + CASE WHEN inserted.[ComplexID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ComplexID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CommunityName = ' + CASE WHEN inserted.[CommunityName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CommunityName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeID = ' + CASE WHEN inserted.[PropertyTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.COMPLEX target
INNER JOIN #ParentMap pm ON pm.UPRID = target.UPRID
WHERE target.CommunityName IN (N'BUILDING COMPLEX', pm.AccountNumber + N' BUILDING COMPLEX')
   OR (EXISTS (SELECT 1 FROM #Stage s WHERE s.GroupKey = pm.GroupKey
                 AND target.CommunityName = s.City + N' BUILDING COMPLEX'));

CREATE INDEX IX_BuildingMap_Lookup ON #BuildingMap (GroupKey, NormalizedFullAddress);

/* Correct the old MAX(X)/MAX(Y) combination only when it is not a real
   source pair, still equals the legacy result, and has source-linked ancestry.
   Leave other existing coordinate values intact. A shared Address must have
   a single agreed replacement pair; otherwise no automatic repair is made. */
IF OBJECT_ID('tempdb..#CoordinateRepair') IS NOT NULL DROP TABLE #CoordinateRepair;
SELECT DISTINCT a.AddressID, src.XCoordinate, src.YCoordinate
INTO #CoordinateRepair
FROM #BuildingSrc src
INNER JOIN #BuildingMap bm ON bm.BuildingKey = src.BuildingKey
INNER JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = bm.BuildingUPRID AND ua.PrimaryInd = 1
INNER JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID
    AND a.NormalizedAddress = src.NormalizedFullAddress
WHERE NOT EXISTS (SELECT a.XCoordinate, a.YCoordinate EXCEPT SELECT src.LegacyMaxX, src.LegacyMaxY)
  AND EXISTS (SELECT a.XCoordinate, a.YCoordinate EXCEPT SELECT src.XCoordinate, src.YCoordinate)
  AND NOT EXISTS (
      SELECT 1 FROM #Stage s WHERE s.IsValid = 1 AND s.NormalizedFullAddress = src.NormalizedFullAddress
        AND NOT EXISTS (SELECT a.XCoordinate, a.YCoordinate EXCEPT SELECT s.XCoordinate, s.YCoordinate))
  AND EXISTS (
      SELECT 1 FROM #Stage s
      INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = s.SourceSystem
          AND x.IdentifierType = N'SOURCE_RECORD_ID' AND x.IdentifierValue = s.SourceRecordID
      INNER JOIN dbo.UPR_CLOSURE cl ON cl.DescendantUPRID = x.UPRID AND cl.AncestorUPRID = src.ParentUPRID
      WHERE s.GroupKey = src.GroupKey AND s.NormalizedFullAddress = src.NormalizedFullAddress AND s.IsValid = 1);

UPDATE a SET XCoordinate = r.XCoordinate, YCoordinate = r.YCoordinate, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'ADDRESS',CAST(NULL AS BIGINT),inserted.[AddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN deleted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN deleted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN deleted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN deleted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN deleted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN deleted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN deleted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN deleted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN deleted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN deleted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN deleted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN inserted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN inserted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN inserted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN inserted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN inserted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.ADDRESS a INNER JOIN #CoordinateRepair r ON r.AddressID = a.AddressID
WHERE (SELECT COUNT(*) FROM #CoordinateRepair other WHERE other.AddressID = r.AddressID) = 1;

/* ADDRESS rows for building keys not yet linked */
IF OBJECT_ID('tempdb..#AddressSrc') IS NOT NULL DROP TABLE #AddressSrc;
SELECT
    AddressKey = b.BuildingKey,
    b.StreetNumber,
    b.StreetName,
    b.StreetType,
    b.City,
    [State] = b.[State],
    b.ZipCode,
    NormalizedAddress = b.NormalizedFullAddress,
    b.YCoordinate,
    b.XCoordinate
INTO #AddressSrc
FROM #BuildingSrc b
WHERE NOT EXISTS (
    SELECT 1
    FROM dbo.UPR_ADDRESS ua
    INNER JOIN dbo.ADDRESS a ON a.AddressID = ua.AddressID
    INNER JOIN #BuildingMap bm ON bm.BuildingUPRID = ua.UPRID
    WHERE bm.BuildingKey = b.BuildingKey
);

/* Remove the former MD fallback on a matched source address when no valid
   state was supplied. The incoming tables do not provide a state for MA. */
UPDATE a SET State = NULL, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'ADDRESS',CAST(NULL AS BIGINT),inserted.[AddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN deleted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN deleted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN deleted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN deleted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN deleted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN deleted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN deleted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN deleted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN deleted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN deleted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN deleted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN inserted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN inserted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN inserted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN inserted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN inserted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.ADDRESS a
INNER JOIN dbo.UPR_ADDRESS ua ON ua.AddressID = a.AddressID AND ua.PrimaryInd = 1
INNER JOIN #BuildingMap bm ON bm.BuildingUPRID = ua.UPRID
INNER JOIN #BuildingSrc src ON src.BuildingKey = bm.BuildingKey
WHERE a.State = N'MD' AND src.State IS NULL;

IF OBJECT_ID('tempdb..#AddressMap') IS NOT NULL DROP TABLE #AddressMap;
CREATE TABLE #AddressMap (
    AuditNewValue NVARCHAR(MAX) NULL,
    AddressKey BIGINT NOT NULL PRIMARY KEY,
    AddressID BIGINT NOT NULL
);

/* Reuse a source-identical Address already present (for example, when only
   the Building-to-Address association was missing from a previous run). */
INSERT INTO #AddressMap (AddressKey, AddressID)
SELECT src.AddressKey, MIN(a.AddressID)
FROM #AddressSrc src
INNER JOIN dbo.ADDRESS a ON a.NormalizedAddress = src.NormalizedAddress
WHERE NOT EXISTS (
    SELECT a.StreetNumber, a.StreetName, a.StreetType, a.City, a.State, a.ZipCode, a.XCoordinate, a.YCoordinate
    EXCEPT
    SELECT src.StreetNumber, src.StreetName, src.StreetType, src.City, src.State, src.ZipCode, src.XCoordinate, src.YCoordinate
)
GROUP BY src.AddressKey;

MERGE dbo.ADDRESS AS t
USING (
    SELECT src.* FROM #AddressSrc src
    WHERE NOT EXISTS (SELECT 1 FROM #AddressMap m WHERE m.AddressKey = src.AddressKey)
) AS s
ON 1 = 0
WHEN NOT MATCHED THEN
    INSERT (StreetNumber, StreetName, StreetType, City, State, ZipCode, NormalizedAddress, YCoordinate, XCoordinate,
            DeletedInd, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
    VALUES (
        s.StreetNumber, s.StreetName, s.StreetType, s.City, s.[State], s.ZipCode,
        s.NormalizedAddress, s.YCoordinate, s.XCoordinate,
        0, @NowUtc, @AuditUser, @AuditUser, @NowUtc
    )
OUTPUT s.AddressKey, inserted.AddressID,
    CONVERT(NVARCHAR(MAX),N'') + N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetSuffix = ' + CASE WHEN inserted.[StreetSuffix] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetSuffix],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetDirection = ' + CASE WHEN inserted.[StreetDirection] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetDirection],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NormalizedAddress = ' + CASE WHEN inserted.[NormalizedAddress] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NormalizedAddress],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'YCoordinate = ' + CASE WHEN inserted.[YCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[YCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'XCoordinate = ' + CASE WHEN inserted.[XCoordinate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[XCoordinate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END INTO #AddressMap (AddressKey, AddressID, AuditNewValue);
SET @AuditDmlRows=@@ROWCOUNT;
INSERT #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT N'ADDRESS',CAST(NULL AS BIGINT),m.AddressID,'INSERT',NULL,m.AuditNewValue
FROM #AddressMap m WHERE m.AuditNewValue IS NOT NULL;


SET @AddressInserted = @@ROWCOUNT;

INSERT INTO dbo.UPR_ADDRESS (UPRID, AddressID, AddressRoleID, PrimaryInd, EffectiveDate, DeletedInd, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'UPR_ADDRESS',inserted.[UPRID],inserted.[UPRAddressID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN inserted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN inserted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    bm.BuildingUPRID,
    am.AddressID,
    @AddrPhysical,
    1,
    CONVERT(DATE, @Now), 0, @AuditUser, @NowUtc, @AuditUser, @NowUtc
FROM #AddressMap am
INNER JOIN #BuildingMap bm ON bm.BuildingKey = am.AddressKey
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.UPR_ADDRESS ua WHERE ua.UPRID = bm.BuildingUPRID AND ua.PrimaryInd = 1
);

PRINT N'Step 8 complete - Building UPRs this run~' + CONVERT(NVARCHAR(20), @BuildingInserted)
    + N'; ADDRESS inserted=' + CONVERT(NVARCHAR(20), @AddressInserted);

/* ============================================================================
   9. Units
      PROPERTY/COMPLEX/CONDO: Unit child of its Building (ParentUPRID=Building)
   ============================================================================ */
PRINT N'Step 9: Insert Unit UPRs + UNIT...';

IF OBJECT_ID('tempdb..#UnitSrc') IS NOT NULL DROP TABLE #UnitSrc;

;WITH UnitBase AS (
    SELECT
        s.StageKey,
        s.GroupKey,
        s.PathType,
        s.SourceSystem,
        s.SourceRecordID,
        s.NormalizedFullAddress,
        s.IsAddressMatchedUnit,
        RealUnitNumber = COALESCE(
            NULLIF(LTRIM(RTRIM(s.CondoUnit)), N''),
            NULLIF(LTRIM(RTRIM(s.UnitNumber)), N'')
        ),
        NeedsUnit = CASE
            /* R19: a Condo record without a unit number is a Property (no Unit), and
               an SDAT row that took its type from an MA record at its address is its
               own Property (no Unit). Condo rows always have a unit number now. A
               blank Unit remains only under a Complex / MultiFamily Property, e.g. a
               C Number Building that an SDAT row without CondoUnit joined. */
            WHEN s.CondoWithoutUnit = 1 THEN 0
            WHEN s.SdatMatchMethod = 'MA_ADDRESS_TYPE' THEN 0
            WHEN s.PathType = N'CONDO' THEN 1
            WHEN NULLIF(LTRIM(RTRIM(s.CondoUnit)), N'') IS NOT NULL THEN 1
            WHEN NULLIF(LTRIM(RTRIM(s.UnitNumber)), N'') IS NOT NULL THEN 1
            WHEN s.PathType = N'COMPLEX' THEN 1
            WHEN s.PropertyType IN (N'MULTI', N'APT', N'CONDO') THEN 1
            ELSE 0
        END
    FROM #Stage s
    WHERE s.IsValid = 1
),
UnitCandidates AS (
    SELECT ub.*,
        BlankMA = SUM(CASE WHEN RealUnitNumber IS NULL AND SourceSystem = N'ADDRESS_MASTER' THEN 1 ELSE 0 END)
            OVER (PARTITION BY GroupKey, NormalizedFullAddress),
        BlankSDAT = SUM(CASE WHEN RealUnitNumber IS NULL AND SourceSystem = N'KDAT'
                AND IsAddressMatchedUnit = 0 THEN 1 ELSE 0 END)
            OVER (PARTITION BY GroupKey, NormalizedFullAddress),
        NumberedUnits = SUM(CASE WHEN RealUnitNumber IS NOT NULL THEN 1 ELSE 0 END)
            OVER (PARTITION BY GroupKey, NormalizedFullAddress)
    FROM UnitBase ub WHERE NeedsUnit = 1
),
UnitJoined AS (
    SELECT
        ub.StageKey,
        ub.GroupKey,
        ub.PathType,
        ub.NormalizedFullAddress,
        /* MA wins confirmed overlaps. A blank source unit number stays NULL
           (no assumed data). Both source identifiers remain linked. */
        UnitNumber = ub.RealUnitNumber,
        ParentUPRID = bm.BuildingUPRID,
        BuildingUPRID = bm.BuildingUPRID,
        BuildingTableID = CAST(NULL AS BIGINT),
        /* Named units match by real number. An unambiguous blank MA/SDAT
           pair with no numbered units shares one slot (September 17 review).
           Other blank rows retain their own slots; no arbitrary matching. An
           SDAT row of another account joined by C Number address never pairs. */
        Rn = ROW_NUMBER() OVER (
            PARTITION BY ub.GroupKey, ub.NormalizedFullAddress,
                CASE WHEN ub.RealUnitNumber IS NULL THEN 0 ELSE 1 END,
                COALESCE(ub.RealUnitNumber, CASE WHEN ub.BlankMA = 1 AND ub.BlankSDAT = 1
                    AND ub.NumberedUnits = 0 AND ub.IsAddressMatchedUnit = 0 THEN N'#MA-SDAT-PAIR'
                    ELSE N'#' + CONVERT(NVARCHAR(20), ub.StageKey) END)
            ORDER BY
                CASE ub.SourceSystem WHEN N'ADDRESS_MASTER' THEN 0 ELSE 1 END,
                ub.StageKey
        ),
        /* Every stage row in the dedup group - including the ones collapsed
           away below - needs to resolve to the SAME surviving Unit for XREF
           linking. Carry that surviving row's own StageKey onto every row. */
        WinnerStageKey = FIRST_VALUE(ub.StageKey) OVER (
            PARTITION BY ub.GroupKey, ub.NormalizedFullAddress,
                CASE WHEN ub.RealUnitNumber IS NULL THEN 0 ELSE 1 END,
                COALESCE(ub.RealUnitNumber, CASE WHEN ub.BlankMA = 1 AND ub.BlankSDAT = 1
                    AND ub.NumberedUnits = 0 AND ub.IsAddressMatchedUnit = 0 THEN N'#MA-SDAT-PAIR'
                    ELSE N'#' + CONVERT(NVARCHAR(20), ub.StageKey) END)
            ORDER BY
                CASE ub.SourceSystem WHEN N'ADDRESS_MASTER' THEN 0 ELSE 1 END,
                ub.StageKey
            ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
        )
    FROM UnitCandidates ub
    INNER JOIN #ParentMap pm ON pm.GroupKey = ub.GroupKey
    INNER JOIN #BuildingMap bm
        ON bm.GroupKey = ub.GroupKey
       AND bm.NormalizedFullAddress = ub.NormalizedFullAddress
    WHERE ub.NeedsUnit = 1
)
/* A CTE is visible to only the one statement after it - materialize it once
   so both #UnitStageMap and #UnitSrc below can be built from the same rows. */
SELECT
    StageKey, GroupKey, PathType, NormalizedFullAddress, UnitNumber,
    ParentUPRID, BuildingUPRID, BuildingTableID, Rn, WinnerStageKey
INTO #UnitJoinedAll
FROM UnitJoined;

SELECT StageKey, WinnerStageKey INTO #UnitStageMap FROM #UnitJoinedAll;
CREATE UNIQUE INDEX UX_UnitStageMap_StageKey ON #UnitStageMap (StageKey);

SELECT
    StageKey, GroupKey, PathType, NormalizedFullAddress, UnitNumber,
    ParentUPRID, BuildingUPRID, BuildingTableID,
    UnitAccountNumber = CAST(NULL AS VARCHAR(50))
INTO #UnitSrc
FROM #UnitJoinedAll
WHERE Rn = 1;

/* R11: an address-matched SDAT condo Unit keeps its own SDAT account, but only
   when the rows sharing that Unit agree on a single account. */
UPDATE us SET UnitAccountNumber = a.AccountNumber
FROM #UnitSrc us
CROSS APPLY (
    SELECT AccountNumber = MAX(st.AccountNumber)
    FROM #UnitStageMap sm
    INNER JOIN #Stage st ON st.StageKey = sm.StageKey
    WHERE sm.WinnerStageKey = us.StageKey AND st.IsAddressMatchedUnit = 1
    HAVING COUNT(DISTINCT st.AccountNumber) = 1
) a;

CREATE UNIQUE INDEX UX_UnitSrc_StageKey ON #UnitSrc (StageKey);
CREATE INDEX IX_UnitSrc_Lookup ON #UnitSrc (GroupKey, NormalizedFullAddress, UnitNumber);

UPDATE us
SET BuildingTableID = b.BuildingID
FROM #UnitSrc us
INNER JOIN dbo.BUILDING b ON b.UPRID = us.BuildingUPRID;

DELETE FROM #UnitSrc WHERE BuildingTableID IS NULL OR ParentUPRID IS NULL;

IF OBJECT_ID('tempdb..#UnitMap') IS NOT NULL DROP TABLE #UnitMap;
CREATE TABLE #UnitMap (
    AuditNewValue NVARCHAR(MAX) NULL,
    StageKey INT NOT NULL PRIMARY KEY,
    UnitUPRID BIGINT NOT NULL,
    GroupKey NVARCHAR(450) NOT NULL
);

/* A newly arrived source row can describe an already loaded numbered Unit.
   Reuse that same structural Unit and attach its new source XREF to it.
   Placeholder numbers alone do not identify a Unit. Only the confirmed
   cross-source pairs in #UnitStageMap may reuse either member's existing Unit. */
/* Reuse the exact source-linked Unit first, including NULL unit numbers and
   Units of a Condo reclassified to Complex above. */
INSERT INTO #UnitMap (StageKey, UnitUPRID, GroupKey)
SELECT src.StageKey, MIN(u.UPRID), MIN(src.GroupKey)
FROM #UnitSrc src
INNER JOIN #UnitStageMap sm ON sm.WinnerStageKey = src.StageKey
INNER JOIN #Stage st ON st.StageKey = sm.StageKey
INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.SourceSystem = st.SourceSystem
    AND x.IdentifierType = N'SOURCE_RECORD_ID' AND x.IdentifierValue = st.SourceRecordID
INNER JOIN dbo.UPR u ON u.UPRID = x.UPRID AND u.ParentUPRID = src.ParentUPRID
    AND u.EntityTypeID = @EtUnit
INNER JOIN dbo.UNIT un ON un.UPRID = u.UPRID
GROUP BY src.StageKey;

INSERT INTO #UnitMap (StageKey, UnitUPRID, GroupKey)
SELECT src.StageKey, MIN(u.UPRID), MIN(src.GroupKey)
FROM #UnitSrc src
/* Same Building = same parent UPR (IX_UPR_Parent_EntityType), then unit number. */
INNER JOIN dbo.UPR u ON u.ParentUPRID = src.ParentUPRID AND u.EntityTypeID = @EtUnit
INNER JOIN dbo.UNIT un ON un.UPRID = u.UPRID AND un.UnitNumber = src.UnitNumber
WHERE src.UnitNumber IS NOT NULL AND src.UnitNumber <> N'N/A'
  AND NOT EXISTS (SELECT 1 FROM #UnitMap m WHERE m.StageKey = src.StageKey)
GROUP BY src.StageKey;

MERGE dbo.UPR AS t
USING (
    SELECT u.*
    FROM #UnitSrc u
    WHERE NOT EXISTS (SELECT 1 FROM #UnitMap m WHERE m.StageKey = u.StageKey)
      AND NOT EXISTS (
        SELECT 1
        FROM dbo.EXTERNAL_IDENTIFIER_XREF x
        INNER JOIN #Stage s ON s.StageKey = u.StageKey
        WHERE x.SourceSystem = s.SourceSystem
          AND x.IdentifierType = N'SOURCE_RECORD_ID'
          AND x.IdentifierValue = s.SourceRecordID
          AND EXISTS (
              SELECT 1 FROM dbo.UPR uu
              WHERE uu.UPRID = x.UPRID AND uu.EntityTypeID = @EtUnit
          )
    )
) AS s
ON 1 = 0
WHEN NOT MATCHED THEN
    INSERT (ParentUPRID, EntityTypeID, AccountNumber, StatusCode, DeletedInd,
            CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
    VALUES (s.ParentUPRID, @EtUnit, s.UnitAccountNumber, N'ACTIVE', 0, @NowUtc, @AuditUser, @AuditUser, @NowUtc)
OUTPUT s.StageKey, inserted.UPRID, s.GroupKey,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN inserted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN inserted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #UnitMap (StageKey, UnitUPRID, GroupKey, AuditNewValue);
SET @AuditDmlRows=@@ROWCOUNT;
INSERT #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT N'UPR',m.UnitUPRID,m.UnitUPRID,'INSERT',NULL,m.AuditNewValue
FROM #UnitMap m WHERE m.AuditNewValue IS NOT NULL;


/* The Unit's Building is UPR.ParentUPRID; UNIT has no BuildingID column. */
INSERT INTO dbo.UNIT (UPRID, UnitNumber, StatusCode,
    DeletedInd, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)

OUTPUT N'UNIT',inserted.[UPRID],inserted.[UnitID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UnitID = ' + CASE WHEN inserted.[UnitID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN inserted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitTypeCode = ' + CASE WHEN inserted.[UnitTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FloorNumber = ' + CASE WHEN inserted.[FloorNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[FloorNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BedroomCount = ' + CASE WHEN inserted.[BedroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BedroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BathroomCount = ' + CASE WHEN inserted.[BathroomCount] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BathroomCount],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'HasLegalIdentity = ' + CASE WHEN inserted.[HasLegalIdentity] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[HasLegalIdentity],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    um.UnitUPRID,
    LEFT(us.UnitNumber, 50),
    N'ACTIVE',
    0, @NowUtc, @AuditUser, @AuditUser, @NowUtc
FROM #UnitMap um
INNER JOIN #UnitSrc us ON us.StageKey = um.StageKey
WHERE NOT EXISTS (SELECT 1 FROM dbo.UNIT x WHERE x.UPRID = um.UnitUPRID);

SET @UnitInserted = @@ROWCOUNT;

/* R11: a reused Unit without an account takes its address-matched SDAT account. */
UPDATE u SET AccountNumber=us.UnitAccountNumber,LastUpdateUserID=@AuditUser,LastUpdateDate=@NowUtc
OUTPUT N'UPR',inserted.[UPRID],inserted.[UPRID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN deleted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN deleted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN deleted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParentUPRID = ' + CASE WHEN inserted.[ParentUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParentUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EntityTypeID = ' + CASE WHEN inserted.[EntityTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EntityTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AccountNumber = ' + CASE WHEN inserted.[AccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
FROM dbo.UPR u
INNER JOIN #UnitMap um ON um.UnitUPRID = u.UPRID
INNER JOIN #UnitSrc us ON us.StageKey = um.StageKey
WHERE u.AccountNumber IS NULL AND us.UnitAccountNumber IS NOT NULL;
SET @UnitAccountsSet = @@ROWCOUNT;
PRINT N'Step 9 complete - UNIT rows inserted: ' + CONVERT(NVARCHAR(20), @UnitInserted);

/* ============================================================================
   10. CONTACT + UPR_CONTACT on parent (required when address present)
   ============================================================================ */
PRINT N'Step 10: CONTACT + UPR_CONTACT on parent UPRs...';

IF OBJECT_ID('tempdb..#ContactSrc') IS NOT NULL DROP TABLE #ContactSrc;
SELECT
    pm.GroupKey,
    pm.UPRID AS ParentUPRID,
    /* Contact row is required; unavailable owner details remain NULL. */
    OrgName = CONVERT(VARCHAR(200), NULLIF(LTRIM(RTRIM(pm.OwnerName)), N''))
INTO #ContactSrc
FROM #ParentMap pm
WHERE EXISTS (
    SELECT 1 FROM #Stage s
    WHERE s.GroupKey = pm.GroupKey AND s.IsValid = 1 AND s.HasRequiredAddress = 1
);

/* Remove the previous account-as-owner fallback, without changing real names. */
UPDATE c SET OrganizationName = src.OrgName, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'CONTACT',CAST(NULL AS BIGINT),inserted.[ContactID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'ContactID = ' + CASE WHEN deleted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactTypeID = ' + CASE WHEN deleted.[ContactTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ContactTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FirstName = ' + CASE WHEN deleted.[FirstName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[FirstName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MiddleName = ' + CASE WHEN deleted.[MiddleName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[MiddleName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastName = ' + CASE WHEN deleted.[LastName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OrganizationName = ' + CASE WHEN deleted.[OrganizationName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[OrganizationName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN deleted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN deleted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine1 = ' + CASE WHEN deleted.[AddressLine1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressLine1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine2 = ' + CASE WHEN deleted.[AddressLine2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressLine2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN deleted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN deleted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN deleted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN deleted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactTypeID = ' + CASE WHEN inserted.[ContactTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FirstName = ' + CASE WHEN inserted.[FirstName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[FirstName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MiddleName = ' + CASE WHEN inserted.[MiddleName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MiddleName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastName = ' + CASE WHEN inserted.[LastName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OrganizationName = ' + CASE WHEN inserted.[OrganizationName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OrganizationName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN inserted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN inserted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine1 = ' + CASE WHEN inserted.[AddressLine1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressLine1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine2 = ' + CASE WHEN inserted.[AddressLine2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressLine2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.CONTACT c
INNER JOIN dbo.UPR_CONTACT uc ON uc.ContactID = c.ContactID AND uc.RoleTypeID = @RoleOwner
INNER JOIN #ContactSrc src ON src.ParentUPRID = uc.UPRID
INNER JOIN #ParentMap pm ON pm.UPRID = src.ParentUPRID
WHERE c.OrganizationName = pm.AccountNumber
  AND (src.OrgName IS NULL OR src.OrgName <> c.OrganizationName);

IF OBJECT_ID('tempdb..#ContactMap') IS NOT NULL DROP TABLE #ContactMap;
CREATE TABLE #ContactMap (
    AuditNewValue NVARCHAR(MAX) NULL,
    GroupKey NVARCHAR(450) NOT NULL PRIMARY KEY,
    ContactID BIGINT NOT NULL,
    ParentUPRID BIGINT NOT NULL
);

MERGE dbo.CONTACT AS t
USING (
    SELECT c.*
    FROM #ContactSrc c
    WHERE NOT EXISTS (
        SELECT 1 FROM dbo.UPR_CONTACT uc
        WHERE uc.UPRID = c.ParentUPRID AND uc.RoleTypeID = @RoleOwner
    )
) AS s
ON 1 = 0
WHEN NOT MATCHED THEN
    INSERT (ContactTypeID, OrganizationName, StatusCode,
            DeletedInd, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
    VALUES (@CtOrg, s.OrgName, N'ACTIVE', 0, @NowUtc, @AuditUser, @AuditUser, @NowUtc)
OUTPUT s.GroupKey, inserted.ContactID, s.ParentUPRID,
    CONVERT(NVARCHAR(MAX),N'') + N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactTypeID = ' + CASE WHEN inserted.[ContactTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FirstName = ' + CASE WHEN inserted.[FirstName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[FirstName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MiddleName = ' + CASE WHEN inserted.[MiddleName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MiddleName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastName = ' + CASE WHEN inserted.[LastName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OrganizationName = ' + CASE WHEN inserted.[OrganizationName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OrganizationName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN inserted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN inserted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine1 = ' + CASE WHEN inserted.[AddressLine1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressLine1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine2 = ' + CASE WHEN inserted.[AddressLine2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressLine2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #ContactMap (GroupKey, ContactID, ParentUPRID, AuditNewValue);
SET @AuditDmlRows=@@ROWCOUNT;
INSERT #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT N'CONTACT',m.ParentUPRID,m.ContactID,'INSERT',NULL,m.AuditNewValue
FROM #ContactMap m WHERE m.AuditNewValue IS NOT NULL;


SET @ContactInserted = @AuditDmlRows;

INSERT INTO dbo.UPR_CONTACT (UPRID, ContactID, RoleTypeID, EffectiveDate, DeletedInd, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'UPR_CONTACT',inserted.[UPRID],inserted.[UPRContactID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRContactID = ' + CASE WHEN inserted.[UPRContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeID = ' + CASE WHEN inserted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    cm.ParentUPRID,
    cm.ContactID,
    @RoleOwner,
    CONVERT(DATE, @Now), 0, @AuditUser, @NowUtc, @AuditUser, @NowUtc
FROM #ContactMap cm
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.UPR_CONTACT uc
    WHERE uc.UPRID = cm.ParentUPRID
      AND uc.ContactID = cm.ContactID
      AND uc.RoleTypeID = @RoleOwner
);
SET @UPRContactInserted = @@ROWCOUNT;

/* R11: an address-matched SDAT condo Unit carries its own SDAT owner. The
   parent never takes a Unit owner (Step 6); conflicting owners add none. */
IF OBJECT_ID('tempdb..#UnitOwnerSrc') IS NOT NULL DROP TABLE #UnitOwnerSrc;
SELECT um.UnitUPRID, OrgName = CONVERT(VARCHAR(200), MAX(NULLIF(LTRIM(RTRIM(st.OwnerName)), N'')))
INTO #UnitOwnerSrc
FROM #Stage st
INNER JOIN #UnitStageMap sm ON sm.StageKey = st.StageKey
INNER JOIN #UnitMap um ON um.StageKey = sm.WinnerStageKey
WHERE st.IsAddressMatchedUnit = 1
GROUP BY um.UnitUPRID
HAVING COUNT(DISTINCT NULLIF(LTRIM(RTRIM(st.OwnerName)), N'')) = 1;

IF OBJECT_ID('tempdb..#UnitContactMap') IS NOT NULL DROP TABLE #UnitContactMap;
CREATE TABLE #UnitContactMap (
    AuditNewValue NVARCHAR(MAX) NULL,
    UnitUPRID BIGINT NOT NULL PRIMARY KEY,
    ContactID BIGINT NOT NULL
);

MERGE dbo.CONTACT AS t
USING (
    SELECT o.*
    FROM #UnitOwnerSrc o
    WHERE NOT EXISTS (
        SELECT 1 FROM dbo.UPR_CONTACT uc
        INNER JOIN dbo.CONTACT c ON c.ContactID = uc.ContactID
        WHERE uc.UPRID = o.UnitUPRID AND uc.RoleTypeID = @RoleOwner
          AND c.OrganizationName = o.OrgName
    )
) AS s
ON 1 = 0
WHEN NOT MATCHED THEN
    INSERT (ContactTypeID, OrganizationName, StatusCode,
            DeletedInd, CreationDate, CreationUserID, LastUpdateUserID, LastUpdateDate)
    VALUES (@CtOrg, s.OrgName, N'ACTIVE', 0, @NowUtc, @AuditUser, @AuditUser, @NowUtc)
OUTPUT s.UnitUPRID, inserted.ContactID,
    CONVERT(NVARCHAR(MAX),N'') + N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactTypeID = ' + CASE WHEN inserted.[ContactTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'FirstName = ' + CASE WHEN inserted.[FirstName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[FirstName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MiddleName = ' + CASE WHEN inserted.[MiddleName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MiddleName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastName = ' + CASE WHEN inserted.[LastName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OrganizationName = ' + CASE WHEN inserted.[OrganizationName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OrganizationName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN inserted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN inserted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine1 = ' + CASE WHEN inserted.[AddressLine1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressLine1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressLine2 = ' + CASE WHEN inserted.[AddressLine2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressLine2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StatusCode = ' + CASE WHEN inserted.[StatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #UnitContactMap (UnitUPRID, ContactID, AuditNewValue);
SET @AuditDmlRows=@@ROWCOUNT;
INSERT #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT N'CONTACT',m.UnitUPRID,m.ContactID,'INSERT',NULL,m.AuditNewValue
FROM #UnitContactMap m WHERE m.AuditNewValue IS NOT NULL;
SET @ContactInserted = @ContactInserted + @AuditDmlRows;

INSERT INTO dbo.UPR_CONTACT (UPRID, ContactID, RoleTypeID, EffectiveDate, DeletedInd, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'UPR_CONTACT',inserted.[UPRID],inserted.[UPRContactID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRContactID = ' + CASE WHEN inserted.[UPRContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeID = ' + CASE WHEN inserted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT cm.UnitUPRID, cm.ContactID, @RoleOwner, CONVERT(DATE, @Now), 0, @AuditUser, @NowUtc, @AuditUser, @NowUtc
FROM #UnitContactMap cm;
SET @UnitOwnerContacts = @@ROWCOUNT;
SET @UPRContactInserted = @UPRContactInserted + @UnitOwnerContacts;
PRINT N'Step 10 complete - CONTACT=' + CONVERT(NVARCHAR(20), @ContactInserted)
    + N' UPR_CONTACT=' + CONVERT(NVARCHAR(20), @UPRContactInserted);

/* ============================================================================
   11. EXTERNAL_IDENTIFIER_XREF (MA / SDAT source record IDs)
       Link to Unit UPR when unit created for that stage row; else parent UPR
   ============================================================================ */
PRINT N'Step 11: EXTERNAL_IDENTIFIER_XREF...';

IF OBJECT_ID('tempdb..#XrefSrc') IS NOT NULL DROP TABLE #XrefSrc;

;WITH StageUnit AS (
    SELECT
        s.StageKey,
        s.SourceSystem,
        s.SourceRecordID,
        s.GroupKey,
        s.AccountNumber,
        UnitNumber = COALESCE(
            NULLIF(LTRIM(RTRIM(s.CondoUnit)), N''),
            NULLIF(LTRIM(RTRIM(s.UnitNumber)), N'')
        ),
        s.NormalizedFullAddress
    FROM #Stage s
    WHERE s.IsValid = 1
)
SELECT
    su.StageKey,
    su.SourceSystem,
    su.SourceRecordID,
    su.AccountNumber,
    TargetUPRID = COALESCE(um.UnitUPRID, pm.UPRID)
INTO #XrefSrc
FROM StageUnit su
INNER JOIN #ParentMap pm ON pm.GroupKey = su.GroupKey
/* Route through #UnitStageMap.WinnerStageKey, not a value match on
   UnitNumber: #UnitSrc.UnitNumber may be the materialized NULL/N'A'
   placeholder (never equal-matches su's raw value), and a stage row whose
   real value was collapsed onto another row's Unit is not itself present in
   #UnitSrc at all. Both cases must still resolve to the shared Unit. */
LEFT JOIN #UnitStageMap usm ON usm.StageKey = su.StageKey
LEFT JOIN #UnitSrc us ON us.StageKey = usm.WinnerStageKey
LEFT JOIN #UnitMap um ON um.StageKey = us.StageKey;

INSERT INTO dbo.EXTERNAL_IDENTIFIER_XREF (
    UPRID, SourceSystem, IdentifierType, IdentifierValue
)
/* MIN() guards the one-row-per-source-record index if the incoming table
   was loaded with duplicate source IDs */

OUTPUT N'EXTERNAL_IDENTIFIER_XREF',inserted.[UPRID],inserted.[ExternalIdentifierID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN inserted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN inserted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN inserted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN inserted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    MIN(x.TargetUPRID),
    x.SourceSystem,
    N'SOURCE_RECORD_ID',
    x.SourceRecordID
FROM #XrefSrc x
WHERE x.TargetUPRID IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF e
    WHERE e.SourceSystem = x.SourceSystem
      AND e.IdentifierType = N'SOURCE_RECORD_ID'
      AND e.IdentifierValue = x.SourceRecordID
)
GROUP BY x.SourceSystem, x.SourceRecordID;
SET @XrefInserted = @@ROWCOUNT;

/* R16: after TO_CONDO the source record belongs to its new Unit, as on a first load.
   R17: also a record R16 linked to a Condo root because it had no unit number (an MA
   or SDAT row under an MA Condo); it now has its Unit (Unit -> Building -> that root).
   No other version links a source record to a Condo root itself. */
UPDATE e SET UPRID = xs.TargetUPRID
OUTPUT N'EXTERNAL_IDENTIFIER_XREF',inserted.[UPRID],inserted.[ExternalIdentifierID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN deleted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN deleted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN deleted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN deleted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN inserted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN inserted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN inserted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN inserted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.EXTERNAL_IDENTIFIER_XREF e
INNER JOIN #XrefSrc xs ON xs.SourceSystem = e.SourceSystem AND xs.SourceRecordID = e.IdentifierValue
    AND e.IdentifierType = N'SOURCE_RECORD_ID' AND xs.TargetUPRID <> e.UPRID
INNER JOIN dbo.UPR r ON r.UPRID = e.UPRID AND r.EntityTypeID = @EtCondo AND r.ParentUPRID IS NULL
INNER JOIN dbo.UPR tu ON tu.UPRID = xs.TargetUPRID AND tu.EntityTypeID = @EtUnit
INNER JOIN dbo.UPR tb ON tb.UPRID = tu.ParentUPRID AND tb.ParentUPRID = r.UPRID;

/* Also store AccountNumber identifiers on parent when present.
   One Account# can legitimately sit on several parents (client: AccountNumber
   is not unique), so every distinct account-to-parent link is kept. */
INSERT INTO dbo.EXTERNAL_IDENTIFIER_XREF (
    UPRID, SourceSystem, IdentifierType, IdentifierValue
)

OUTPUT N'EXTERNAL_IDENTIFIER_XREF',inserted.[UPRID],inserted.[ExternalIdentifierID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN inserted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN inserted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN inserted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN inserted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT DISTINCT
    t.UPRID,
    CASE WHEN s.SourceSystem = N'KDAT' THEN N'KDAT' ELSE N'ADDRESS_MASTER' END,
    N'ACCOUNT_NUMBER',
    s.AccountNumber
FROM #Stage s
INNER JOIN #ParentMap pm ON pm.GroupKey = s.GroupKey
/* R11: an address-matched SDAT condo account identifies its Unit. */
LEFT JOIN #XrefSrc xs ON xs.StageKey = s.StageKey AND s.IsAddressMatchedUnit = 1
CROSS APPLY (SELECT UPRID = CASE WHEN s.IsAddressMatchedUnit = 1
    THEN NULLIF(xs.TargetUPRID, pm.UPRID) ELSE pm.UPRID END) t
WHERE s.IsValid = 1
  AND s.AccountNumber IS NOT NULL
  AND t.UPRID IS NOT NULL
  AND NOT EXISTS (
      SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF e
      WHERE e.UPRID = t.UPRID
        AND e.SourceSystem = CASE WHEN s.SourceSystem = N'KDAT' THEN N'KDAT' ELSE N'ADDRESS_MASTER' END
        AND e.IdentifierType = N'ACCOUNT_NUMBER'
        AND e.IdentifierValue = s.AccountNumber
  );
SET @XrefInserted = @XrefInserted + @@ROWCOUNT;

/* SEARCH-002: retain source-qualified parcels on the source target and root.
   Do not infer global uniqueness or reject an otherwise valid missing parcel.
   Existing identifiers are retained as provenance; source-change retirement is
   a separate policy, as with the existing account identifiers. */
;WITH ParcelLinks AS (
    SELECT x.TargetUPRID AS UPRID, s.SourceSystem, s.ParcelID
    FROM #XrefSrc x JOIN #Stage s ON s.StageKey = x.StageKey
    WHERE s.IsValid = 1 AND s.ParcelID IS NOT NULL
    UNION
    SELECT pm.UPRID, s.SourceSystem, s.ParcelID
    FROM #Stage s JOIN #ParentMap pm ON pm.GroupKey = s.GroupKey
    WHERE s.IsValid = 1 AND s.ParcelID IS NOT NULL
      AND s.IsAddressMatchedUnit = 0  /* R11: a condo parcel stays on its Unit */
)
INSERT INTO dbo.EXTERNAL_IDENTIFIER_XREF (UPRID, SourceSystem, IdentifierType, IdentifierValue)

OUTPUT N'EXTERNAL_IDENTIFIER_XREF',inserted.[UPRID],inserted.[ExternalIdentifierID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'ExternalIdentifierID = ' + CASE WHEN inserted.[ExternalIdentifierID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ExternalIdentifierID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SourceSystem = ' + CASE WHEN inserted.[SourceSystem] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SourceSystem],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierType = ' + CASE WHEN inserted.[IdentifierType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'IdentifierValue = ' + CASE WHEN inserted.[IdentifierValue] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[IdentifierValue],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT p.UPRID, p.SourceSystem, N'PARCEL_ID', p.ParcelID
FROM ParcelLinks p
WHERE NOT EXISTS (SELECT 1 FROM dbo.EXTERNAL_IDENTIFIER_XREF x
    WHERE x.UPRID = p.UPRID AND x.SourceSystem = p.SourceSystem
      AND x.IdentifierType = N'PARCEL_ID' AND x.IdentifierValue = p.ParcelID);
SET @XrefInserted = @XrefInserted + @@ROWCOUNT;

PRINT N'Step 11 complete - XREF inserted: ' + CONVERT(NVARCHAR(20), @XrefInserted);

/* ============================================================================
   12. Rebuild UPR_CLOSURE from ParentUPRID
   ============================================================================ */
PRINT N'Step 12: Rebuild UPR_CLOSURE...';

/* September 30 contract: Level is the number of parent edges from this
   row's AncestorUPRID to DescendantUPRID. Every self row is 0; direct links
   are 1. Root depth remains a separate report value. Root traversal below
   validates that ParentUPRID forms rooted trees before creating any paths. */
IF OBJECT_ID('tempdb..#UPRLevels') IS NOT NULL DROP TABLE #UPRLevels;
CREATE TABLE #UPRLevels (UPRID BIGINT NOT NULL PRIMARY KEY, [Level] INT NOT NULL);
INSERT INTO #UPRLevels (UPRID, [Level])
SELECT UPRID, 0 FROM dbo.UPR WHERE ParentUPRID IS NULL;
DECLARE @LevelsAdded INT = 1;
WHILE @LevelsAdded > 0
BEGIN
    INSERT INTO #UPRLevels (UPRID, [Level])
    SELECT child.UPRID, parent.[Level] + 1
    FROM dbo.UPR child
    INNER JOIN #UPRLevels parent ON parent.UPRID = child.ParentUPRID
    WHERE NOT EXISTS (SELECT 1 FROM #UPRLevels seen WHERE seen.UPRID = child.UPRID);
    SET @LevelsAdded = @@ROWCOUNT;
END;
IF EXISTS (SELECT 1 FROM dbo.UPR u
           WHERE NOT EXISTS (SELECT 1 FROM #UPRLevels l WHERE l.UPRID = u.UPRID))
    THROW 50005, 'UPR hierarchy contains a cycle or an unreachable parent; cannot calculate closure levels.', 1;

/* Build the expected paths separately, then apply only real differences.
   Unchanged loads must not produce thousands of delete/reinsert audit events. */
IF OBJECT_ID('tempdb..#ExpectedClosure') IS NOT NULL DROP TABLE #ExpectedClosure;
CREATE TABLE #ExpectedClosure (
    AncestorUPRID BIGINT NOT NULL,
    DescendantUPRID BIGINT NOT NULL,
    [Level] INT NOT NULL,
    PRIMARY KEY (AncestorUPRID, DescendantUPRID)
);
INSERT INTO #ExpectedClosure (AncestorUPRID, DescendantUPRID, [Level])
SELECT UPRID, UPRID, 0 FROM #UPRLevels;
DECLARE @ClosureAdded INT = 1;
WHILE @ClosureAdded > 0
BEGIN
    INSERT INTO #ExpectedClosure (AncestorUPRID, DescendantUPRID, [Level])
    SELECT c.AncestorUPRID, child.UPRID, c.[Level] + 1
    FROM #ExpectedClosure c
    INNER JOIN dbo.UPR child ON child.ParentUPRID = c.DescendantUPRID
    WHERE NOT EXISTS (SELECT 1 FROM #ExpectedClosure x
        WHERE x.AncestorUPRID = c.AncestorUPRID AND x.DescendantUPRID = child.UPRID);
    SET @ClosureAdded = @@ROWCOUNT;
END;
DELETE c
OUTPUT N'UPR_CLOSURE',deleted.[DescendantUPRID],deleted.[DescendantUPRID],'DELETE',
    CONVERT(NVARCHAR(MAX),N'') + N'Level = ' + CASE WHEN deleted.[Level] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Level],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AncestorUPRID = ' + CASE WHEN deleted.[AncestorUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AncestorUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DescendantUPRID = ' + CASE WHEN deleted.[DescendantUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DescendantUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CAST(NULL AS NVARCHAR(MAX))
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
 FROM dbo.UPR_CLOSURE c
WHERE NOT EXISTS (SELECT 1 FROM #ExpectedClosure e
    WHERE e.AncestorUPRID = c.AncestorUPRID AND e.DescendantUPRID = c.DescendantUPRID);
UPDATE c SET [Level] = e.[Level]
OUTPUT N'UPR_CLOSURE',inserted.[DescendantUPRID],inserted.[DescendantUPRID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'Level = ' + CASE WHEN deleted.[Level] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[Level],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AncestorUPRID = ' + CASE WHEN deleted.[AncestorUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AncestorUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DescendantUPRID = ' + CASE WHEN deleted.[DescendantUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DescendantUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'Level = ' + CASE WHEN inserted.[Level] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Level],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AncestorUPRID = ' + CASE WHEN inserted.[AncestorUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AncestorUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DescendantUPRID = ' + CASE WHEN inserted.[DescendantUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DescendantUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.UPR_CLOSURE c
INNER JOIN #ExpectedClosure e
    ON e.AncestorUPRID = c.AncestorUPRID AND e.DescendantUPRID = c.DescendantUPRID
WHERE c.[Level] IS NULL OR c.[Level] <> e.[Level];
INSERT INTO dbo.UPR_CLOSURE (AncestorUPRID, DescendantUPRID, [Level])

OUTPUT N'UPR_CLOSURE',inserted.[DescendantUPRID],inserted.[DescendantUPRID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'Level = ' + CASE WHEN inserted.[Level] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Level],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AncestorUPRID = ' + CASE WHEN inserted.[AncestorUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AncestorUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DescendantUPRID = ' + CASE WHEN inserted.[DescendantUPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DescendantUPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT e.AncestorUPRID, e.DescendantUPRID, e.[Level] FROM #ExpectedClosure e
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE c
    WHERE c.AncestorUPRID = e.AncestorUPRID AND c.DescendantUPRID = e.DescendantUPRID);

/* Preserve the client's existing Level type/nullability and dependent indexes.
   The synchronization above fills NULL/incorrect values with calculated distances.
   Do not ALTER COLUMN or add a new CHECK constraint during the data load. */
IF EXISTS(SELECT 1 FROM dbo.UPR_CLOSURE WHERE [Level] IS NULL OR [Level]<0)
    THROW 50005,'Closure synchronization left a NULL or negative distance. The load was rolled back.',1;

/* Pair uniqueness and traversal indexes were ensured in Step 0. */

/* Link the same source address records to their parent and Units as well.
   This creates associations, not extra addresses or guessed address values. */
IF OBJECT_ID('tempdb..#HierarchyAddressLinks') IS NOT NULL DROP TABLE #HierarchyAddressLinks;
;WITH AddressLinks AS (
    SELECT pm.UPRID, ua.AddressID
    FROM #ParentMap pm
    INNER JOIN #BuildingMap bm ON bm.GroupKey = pm.GroupKey
    INNER JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = bm.BuildingUPRID AND ua.PrimaryInd = 1
    UNION
    SELECT u.UPRID, ua.AddressID
    FROM #BuildingMap bm
    INNER JOIN dbo.UPR u ON u.ParentUPRID = bm.BuildingUPRID AND u.EntityTypeID = @EtUnit
    INNER JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = bm.BuildingUPRID AND ua.PrimaryInd = 1
)
SELECT UPRID, AddressID INTO #HierarchyAddressLinks FROM AddressLinks;

;WITH NumberedLinks AS (
    SELECT UPRID, AddressID, Rn = ROW_NUMBER() OVER (PARTITION BY UPRID ORDER BY AddressID)
    FROM #HierarchyAddressLinks
)
INSERT INTO dbo.UPR_ADDRESS (UPRID, AddressID, AddressRoleID, PrimaryInd, EffectiveDate, DeletedInd, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'UPR_ADDRESS',inserted.[UPRID],inserted.[UPRAddressID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN inserted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN inserted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT l.UPRID, l.AddressID, @AddrPhysical,
    CASE WHEN l.Rn = 1 AND NOT EXISTS (
        SELECT 1 FROM dbo.UPR_ADDRESS p WHERE p.UPRID = l.UPRID AND p.PrimaryInd = 1
    ) THEN 1 ELSE 0 END,
    CONVERT(DATE, @Now), 0, @AuditUser, @NowUtc, @AuditUser, @NowUtc
FROM NumberedLinks l
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS ua
    WHERE ua.UPRID = l.UPRID AND ua.AddressID = l.AddressID);

/* Restore a missing primary flag even when the parent/Unit association
   already existed and therefore did not need another INSERT above. */
;WITH PrimaryHierarchyAddress AS (
    SELECT ua.UPRID, UPRAddressID = MIN(ua.UPRAddressID)
    FROM #HierarchyAddressLinks l
    INNER JOIN dbo.UPR_ADDRESS ua ON ua.UPRID = l.UPRID AND ua.AddressID = l.AddressID
    WHERE NOT EXISTS (SELECT 1 FROM dbo.UPR_ADDRESS p WHERE p.UPRID = ua.UPRID AND p.PrimaryInd = 1)
    GROUP BY ua.UPRID
)
UPDATE ua SET PrimaryInd = 1, LastUpdateUserID = @AuditUser, LastUpdateDate = @NowUtc
OUTPUT N'UPR_ADDRESS',inserted.[UPRID],inserted.[UPRAddressID],'UPDATE',
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN deleted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN deleted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN deleted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN deleted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN deleted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN deleted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN deleted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN deleted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN deleted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN deleted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN deleted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN deleted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),deleted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END,
    CONVERT(NVARCHAR(MAX),N'') + N'UPRAddressID = ' + CASE WHEN inserted.[UPRAddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRAddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressID = ' + CASE WHEN inserted.[AddressID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'AddressRoleID = ' + CASE WHEN inserted.[AddressRoleID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[AddressRoleID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PrimaryInd = ' + CASE WHEN inserted.[PrimaryInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PrimaryInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)

FROM dbo.UPR_ADDRESS ua
INNER JOIN PrimaryHierarchyAddress p ON p.UPRAddressID = ua.UPRAddressID;

/* Share each parent's source contact with its Building/Unit/ADU descendants. */
INSERT INTO dbo.UPR_CONTACT (UPRID, ContactID, RoleTypeID, EffectiveDate, DeletedInd, CreationUserID, CreationDate, LastUpdateUserID, LastUpdateDate)

OUTPUT N'UPR_CONTACT',inserted.[UPRID],inserted.[UPRContactID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRContactID = ' + CASE WHEN inserted.[UPRContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ContactID = ' + CASE WHEN inserted.[ContactID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ContactID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'RoleTypeID = ' + CASE WHEN inserted.[RoleTypeID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[RoleTypeID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EffectiveDate = ' + CASE WHEN inserted.[EffectiveDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EffectiveDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'EndDate = ' + CASE WHEN inserted.[EndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[EndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'DeletedInd = ' + CASE WHEN inserted.[DeletedInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[DeletedInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationUserID = ' + CASE WHEN inserted.[CreationUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CreationDate = ' + CASE WHEN inserted.[CreationDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CreationDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateUserID = ' + CASE WHEN inserted.[LastUpdateUserID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateUserID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdateDate = ' + CASE WHEN inserted.[LastUpdateDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdateDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT DISTINCT cl.DescendantUPRID, uc.ContactID, uc.RoleTypeID, CONVERT(DATE, @Now), 0, @AuditUser, @NowUtc, @AuditUser, @NowUtc
FROM #ParentMap pm
INNER JOIN dbo.UPR_CONTACT uc ON uc.UPRID = pm.UPRID AND uc.RoleTypeID = @RoleOwner
INNER JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = pm.UPRID
WHERE cl.DescendantUPRID <> pm.UPRID
  AND NOT EXISTS (SELECT 1 FROM dbo.UPR_CONTACT existing
      WHERE existing.UPRID = cl.DescendantUPRID AND existing.ContactID = uc.ContactID
        AND existing.RoleTypeID = uc.RoleTypeID);

SET @UPRContactInserted = @UPRContactInserted + @@ROWCOUNT;
SET @ClosureRows = (SELECT COUNT(*) FROM dbo.UPR_CLOSURE);
PRINT N'Step 12 complete - UPR_CLOSURE rows: ' + CONVERT(NVARCHAR(20), @ClosureRows);

/* ============================================================================
   13. UPRSTATUSHISTORY for new parent UPRs
   ============================================================================ */
PRINT N'Step 13: UPRSTATUSHISTORY for new parents...';

INSERT INTO dbo.UPRSTATUSHISTORY (
    UPRID, SDATAccountNumber, OldStatusCode, NewStatusCode, ChangeReason,
    ParcelID, Owner, PropertyTypeCode, ChangeSource, UpdatedBy, LastUpdated, Notes
)

OUTPUT N'UPRSTATUSHISTORY',inserted.[UPRID],inserted.[UPRStatusHistoryID],'INSERT',
    CAST(NULL AS NVARCHAR(MAX)),
    CONVERT(NVARCHAR(MAX),N'') + N'UPRStatusHistoryID = ' + CASE WHEN inserted.[UPRStatusHistoryID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRStatusHistoryID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UPRID = ' + CASE WHEN inserted.[UPRID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UPRID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'SDATAccountNumber = ' + CASE WHEN inserted.[SDATAccountNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[SDATAccountNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'CNumber = ' + CASE WHEN inserted.[CNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[CNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OldStatusCode = ' + CASE WHEN inserted.[OldStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OldStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'NewStatusCode = ' + CASE WHEN inserted.[NewStatusCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[NewStatusCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeReason = ' + CASE WHEN inserted.[ChangeReason] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ChangeReason],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ParcelID = ' + CASE WHEN inserted.[ParcelID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ParcelID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyName = ' + CASE WHEN inserted.[PropertyName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Owner = ' + CASE WHEN inserted.[Owner] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Owner],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetNumber = ' + CASE WHEN inserted.[StreetNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetName = ' + CASE WHEN inserted.[StreetName] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetName],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'StreetType = ' + CASE WHEN inserted.[StreetType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[StreetType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'City = ' + CASE WHEN inserted.[City] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[City],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'State = ' + CASE WHEN inserted.[State] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[State],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ZipCode = ' + CASE WHEN inserted.[ZipCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ZipCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'PropertyTypeCode = ' + CASE WHEN inserted.[PropertyTypeCode] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[PropertyTypeCode],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'ChangeSource = ' + CASE WHEN inserted.[ChangeSource] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[ChangeSource],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UpdatedBy = ' + CASE WHEN inserted.[UpdatedBy] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UpdatedBy],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LastUpdated = ' + CASE WHEN inserted.[LastUpdated] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LastUpdated],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Notes = ' + CASE WHEN inserted.[Notes] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Notes],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'LevelInd = ' + CASE WHEN inserted.[LevelInd] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[LevelInd],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'BuildingID = ' + CASE WHEN inserted.[BuildingID] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[BuildingID],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitNumber = ' + CASE WHEN inserted.[UnitNumber] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitNumber],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'UnitType = ' + CASE WHEN inserted.[UnitType] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[UnitType],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipStartDate = ' + CASE WHEN inserted.[OwnershipStartDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnershipStartDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'OwnershipEndDate = ' + CASE WHEN inserted.[OwnershipEndDate] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[OwnershipEndDate],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Email = ' + CASE WHEN inserted.[Email] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Email],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'Phone = ' + CASE WHEN inserted.[Phone] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[Phone],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress1 = ' + CASE WHEN inserted.[MaillingAddress1] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MaillingAddress1],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END + NCHAR(10) +
        N'MaillingAddress2 = ' + CASE WHEN inserted.[MaillingAddress2] IS NULL THEN N'<NULL>' ELSE N'"' + REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(NVARCHAR(MAX),inserted.[MaillingAddress2],126),N'\',N'\\'),N'"',N'""'),NCHAR(13),N'\r'),NCHAR(10),N'\n') + N'"' END
INTO #AuditEvents(EntityName,UPRID,EntityRecordID,OperationType,OldValues,NewValue)
SELECT
    pm.UPRID,
    pm.AccountNumber,
    NULL,
    N'ACTIVE',
    N'Initial hierarchical load',
    pm.ParcelID,
    LEFT(pm.OwnerName, 100),
    pm.PropertyType,
    N'HIER_LOAD',
    @RunUser,
    @Now,
    N'Parent UPR created PathType=' + pm.PathType
FROM #ParentMap pm
WHERE NOT EXISTS (SELECT 1 FROM #ParentSkip ps WHERE ps.GroupKey = pm.GroupKey)
  AND NOT EXISTS (
      SELECT 1 FROM dbo.UPRSTATUSHISTORY h
      WHERE h.UPRID = pm.UPRID AND h.NewStatusCode = N'ACTIVE' AND h.ChangeSource = N'HIER_LOAD'
  );
SET @StatusHistInserted = @@ROWCOUNT;
PRINT N'Step 13 complete - status history: ' + CONVERT(NVARCHAR(20), @StatusHistInserted);

/* ============================================================================
   14. Persist row audit events and batch summary
   ============================================================================ */
PRINT N'Step 14: AuditLog...';

/* Omit no-op UPDATE events. Binary comparison preserves case/trailing-space changes. */
DELETE FROM #AuditEvents WHERE OperationType='UPDATE'
    AND CONVERT(VARBINARY(MAX),OldValues)=CONVERT(VARBINARY(MAX),NewValue);
IF EXISTS(SELECT 1 FROM #AuditEntityMap m WHERE m.EntityID IS NULL
    OR (SELECT COUNT(*) FROM dbo.REF_ENTITY_IDENTIFICATION e WHERE e.EntityName=m.EntityName)<>1
    OR (SELECT COUNT(*) FROM dbo.REF_ENTITY_IDENTIFICATION e WHERE e.EntityID=m.EntityID)<>1
    OR NOT EXISTS(SELECT 1 FROM dbo.REF_ENTITY_IDENTIFICATION e WHERE e.EntityID=m.EntityID AND e.EntityName=m.EntityName))
    THROW 50004,'An audit entity mapping changed during loading; no audit insert was attempted.',1;
IF OBJECT_ID('tempdb..#AuditCounts') IS NOT NULL DROP TABLE #AuditCounts;
SELECT EntityName AS TableName,
    RowsInserted=SUM(CONVERT(BIGINT,CASE WHEN OperationType='INSERT' THEN 1 ELSE 0 END)),
    RowsUpdated=SUM(CONVERT(BIGINT,CASE WHEN OperationType='UPDATE' THEN 1 ELSE 0 END)),
    RowsDeleted=SUM(CONVERT(BIGINT,CASE WHEN OperationType='DELETE' THEN 1 ELSE 0 END))
INTO #AuditCounts FROM #AuditEvents GROUP BY EntityName;
DECLARE @UPRRowsInserted BIGINT=0,@UPRRowsUpdated BIGINT=0,@UPRRowsDeleted BIGINT=0,@UPRDistinctWritten BIGINT=0;
DECLARE @UPRTotalAfterLoad BIGINT=(SELECT COUNT_BIG(*) FROM dbo.UPR);
SELECT @UPRRowsInserted=RowsInserted,@UPRRowsUpdated=RowsUpdated,@UPRRowsDeleted=RowsDeleted
FROM #AuditCounts WHERE TableName=N'UPR';
SELECT @UPRDistinctWritten=COUNT_BIG(DISTINCT UPRID) FROM #AuditEvents
WHERE EntityName=N'UPR' AND OperationType IN('INSERT','UPDATE');
DECLARE @AuditRowsWritten BIGINT=0,@AuditBatchEnd BIGINT,@AuditExpected BIGINT,@AuditWritten INT;
DECLARE @AuditPrefix NVARCHAR(100)=N'RunID = '+CONVERT(NVARCHAR(36),@AuditRunID)+NCHAR(10);
IF OBJECT_ID('tempdb..#PersistedAuditIDs') IS NOT NULL DROP TABLE #PersistedAuditIDs;
CREATE TABLE #PersistedAuditIDs(AuditID INT NOT NULL PRIMARY KEY);
/* Bound each audit INSERT to 10,000 events. Capture is set-based; no per-record
   cursor, permanent helper table or trigger installation is required. */
DECLARE @RowAuditSql NVARCHAR(MAX)=N'INSERT dbo.AuditLog
    (UPRID,EntityNameID,EntityRecordID,OperationType,UpdatedBy,LastUpdated,
     CreationUserID,CreationDate,LastUpdateUserID,LastUpdateDate,OldValues,'+QUOTENAME(@AuditNewColumn)+N')
    OUTPUT inserted.AuditID INTO #PersistedAuditIDs(AuditID)
    SELECT e.UPRID,m.EntityID,e.EntityRecordID,e.OperationType,@who,@at,@who,@utc,@who,@utc,
        CASE WHEN e.OldValues IS NULL THEN NULL ELSE @prefix+e.OldValues END,
        CASE WHEN e.NewValue IS NULL THEN NULL ELSE @prefix+e.NewValue END
    FROM #AuditEvents e JOIN #AuditEntityMap m ON m.EntityName=e.EntityName
    WHERE e.EventID<=@last;
    SET @written=@@ROWCOUNT;';
WHILE EXISTS(SELECT 1 FROM #AuditEvents)
BEGIN
    SELECT @AuditBatchEnd=MAX(EventID) FROM (SELECT TOP(10000) EventID FROM #AuditEvents ORDER BY EventID) batch;
    SELECT @AuditExpected=COUNT_BIG(*) FROM #AuditEvents WHERE EventID<=@AuditBatchEnd;
    SET @AuditWritten=0;
    EXEC sys.sp_executesql @RowAuditSql,
        N'@who NVARCHAR(100),@at DATETIME2(0),@utc DATETIME2(0),@prefix NVARCHAR(100),@last BIGINT,@written INT OUTPUT',
        @who=@AuditUser,@at=@Now,@utc=@NowUtc,@prefix=@AuditPrefix,@last=@AuditBatchEnd,@written=@AuditWritten OUTPUT;
    IF @AuditWritten<>@AuditExpected
        THROW 50004,'Audit row count did not match captured changes; transaction will be rolled back.',1;
    SET @AuditRowsWritten+=@AuditWritten;
    DELETE FROM #AuditEvents WHERE EventID<=@AuditBatchEnd;
END;
IF EXISTS(SELECT 1 FROM #PersistedAuditIDs p LEFT JOIN dbo.AuditLog a ON a.AuditID=p.AuditID WHERE a.AuditID IS NULL)
    THROW 50004,'A captured audit row was not retained; transaction will be rolled back.',1;
DECLARE @LoadSummary NVARCHAR(MAX)=@AuditPrefix
    +N'Event = UPR_HIER_LOAD'+NCHAR(10)
    +N'Source rows read = '+CONVERT(NVARCHAR(30),CONVERT(BIGINT,@MARead)+@SDATRead)+NCHAR(10)
    +N'UPR rows inserted = '+CONVERT(NVARCHAR(30),@UPRRowsInserted)+NCHAR(10)
    +N'UPR rows updated = '+CONVERT(NVARCHAR(30),@UPRRowsUpdated)+NCHAR(10)
    +N'UPR rows deleted = '+CONVERT(NVARCHAR(30),@UPRRowsDeleted)+NCHAR(10)
    +N'Distinct UPR records inserted or updated = '+CONVERT(NVARCHAR(30),@UPRDistinctWritten)+NCHAR(10)
    +N'Condo units reparented = '+CONVERT(NVARCHAR(30),@CondoUnitsReparented)+NCHAR(10)
    +N'UPR records in database = '+CONVERT(NVARCHAR(30),@UPRTotalAfterLoad)+NCHAR(10)
    +N'Row audit entries written = '+CONVERT(NVARCHAR(30),@AuditRowsWritten)+NCHAR(10)
    +N'Closure rows = '+CONVERT(NVARCHAR(30),@ClosureRows);
/* The client column is NewValue VARCHAR(MAX); prior project databases used
   NewValues NVARCHAR(MAX). Bind the selected name only inside dynamic SQL, so
   neither absent alternative can cause an invalid-column compilation error.
   Capture identity inside that same scope and pass values as parameters. */
/* Recheck after business triggers have run; never send a NULL or remapped ID. */
IF @SummaryEntityID IS NULL
    THROW 50004,'Summary audit EntityNameID is NULL; audit INSERT was not attempted.',1;
IF (SELECT COUNT(*) FROM dbo.REF_ENTITY_IDENTIFICATION WHERE EntityName=N'UPR_HIER_LOAD')<>1
 OR (SELECT COUNT(*) FROM dbo.REF_ENTITY_IDENTIFICATION WHERE EntityID=@SummaryEntityID)<>1
 OR NOT EXISTS(SELECT 1 FROM dbo.REF_ENTITY_IDENTIFICATION
               WHERE EntityName=N'UPR_HIER_LOAD' AND EntityID=@SummaryEntityID)
    THROW 50004,'Summary audit dictionary mapping changed during loading; transaction will be rolled back.',1;
DECLARE @SummaryAuditID INT;
DECLARE @AuditInsertSql NVARCHAR(MAX) = N'INSERT INTO dbo.AuditLog
    (EntityNameID,EntityRecordID,OperationType,UpdatedBy,LastUpdated,
     CreationUserID,CreationDate,LastUpdateUserID,LastUpdateDate,' + QUOTENAME(@AuditNewColumn) + N')
    VALUES(@entity,0,N''INSERT'',@who,@at,@who,@utc,@who,@utc,@payload);
    SET @audit=CONVERT(INT,SCOPE_IDENTITY());';
EXEC sys.sp_executesql @AuditInsertSql,
    N'@entity INT,@who NVARCHAR(100),@at DATETIME2(0),@utc DATETIME2(0),@payload NVARCHAR(MAX),@audit INT OUTPUT',
    @entity=@SummaryEntityID,@who=@AuditUser,@at=@Now,@utc=@NowUtc,@payload=@LoadSummary,@audit=@SummaryAuditID OUTPUT;
IF @SummaryAuditID IS NULL OR NOT EXISTS(
    SELECT 1 FROM dbo.AuditLog WHERE AuditID=@SummaryAuditID AND EntityNameID=@SummaryEntityID
      AND EntityRecordID=0 AND OperationType=N'INSERT')
    THROW 50004,'Summary audit INSERT did not retain the expected row. Check AuditLog triggers; the load will be rolled back.',1;
SET @AuditInserted = 1;
COMMIT TRANSACTION;
EXEC sys.sp_set_session_context @key = N'UPR_AuditRunID', @value = @PreviousAuditRun;

PRINT N'================================================================';
PRINT N'UPR hierarchical load COMPLETE';
PRINT N'Audit RunID: ' + CONVERT(NVARCHAR(36), @AuditRunID);
PRINT N'----------------------------------------------------------------';
PRINT N'MA rows read                 : ' + CONVERT(NVARCHAR(20), @MARead);
PRINT N'SDAT rows read               : ' + CONVERT(NVARCHAR(20), @SDATRead);
PRINT N'Stage rows                   : ' + CONVERT(NVARCHAR(20), @StageRows);
PRINT N'Valid loadable rows          : ' + CONVERT(NVARCHAR(20), @ValidRows);
PRINT N'Invalid rows                 : ' + CONVERT(NVARCHAR(20), @InvalidRows);
PRINT N'Review_Q inserted            : ' + CONVERT(NVARCHAR(20), @ReviewInserted);
PRINT N'Parent groups COMPLEX/PROP/CONDO: '
    + CONVERT(NVARCHAR(20), @ComplexGroups) + N' / '
    + CONVERT(NVARCHAR(20), @PropertyGroups) + N' / '
    + CONVERT(NVARCHAR(20), @CondoGroups);
PRINT N'UPR rows inserted            : ' + CONVERT(NVARCHAR(30),@UPRRowsInserted);
PRINT N'UPR rows updated             : ' + CONVERT(NVARCHAR(30),@UPRRowsUpdated);
PRINT N'UPR rows deleted             : ' + CONVERT(NVARCHAR(30),@UPRRowsDeleted);
PRINT N'Distinct UPR records written : ' + CONVERT(NVARCHAR(30),@UPRDistinctWritten);
PRINT N'Condo units reparented       : ' + CONVERT(NVARCHAR(20),@CondoUnitsReparented);
PRINT N'UPR records in database      : ' + CONVERT(NVARCHAR(30),@UPRTotalAfterLoad);
PRINT N'Row audit entries written    : ' + CONVERT(NVARCHAR(30),@AuditRowsWritten);
PRINT N'New parent UPRs              : ' + CONVERT(NVARCHAR(20), @ParentInserted);
PRINT N'COMPLEX / PROPERTY / CONDO   : '
    + CONVERT(NVARCHAR(20), @ComplexInserted) + N' / '
    + CONVERT(NVARCHAR(20), @PropertyInserted) + N' / '
    + CONVERT(NVARCHAR(20), @CondoInserted);
PRINT N'Building UPRs (new this run) : ' + CONVERT(NVARCHAR(20), @BuildingInserted);
PRINT N'UNIT rows inserted           : ' + CONVERT(NVARCHAR(20), @UnitInserted);
PRINT N'ADDRESS rows inserted        : ' + CONVERT(NVARCHAR(20), @AddressInserted);
PRINT N'CONTACT / UPR_CONTACT        : '
    + CONVERT(NVARCHAR(20), @ContactInserted) + N' / '
    + CONVERT(NVARCHAR(20), @UPRContactInserted);
PRINT N'XREF inserted                : ' + CONVERT(NVARCHAR(20), @XrefInserted);
PRINT N'UPR_CLOSURE rows             : ' + CONVERT(NVARCHAR(20), @ClosureRows);
PRINT N'StatusHistory inserted       : ' + CONVERT(NVARCHAR(20), @StatusHistInserted);
PRINT N'Audit batch summaries        : ' + CONVERT(NVARCHAR(20), @AuditInserted);
PRINT N'Elapsed seconds              : '
    + CONVERT(NVARCHAR(20), DATEDIFF(SECOND, @BatchStart, SYSDATETIME()));
PRINT N'NOTE: Safe to re-run - existing UPRs are reused, not duplicated.';
PRINT N'================================================================';

/* Results tab: statistical report first. Row-level detail grids can reach
   millions of rows on a full load, so they appear only when requested. */
/* R16: CondoUnit statistics and Condo entity check. */
DECLARE @SdatWithUnit INT, @SdatNoUnit INT, @SdatNoUnitReview INT, @SdatNoUnitMA INT, @SdatNoUnitFlagged INT,
    @SdatNoUnitCNumber INT, @SdatNoUnitMAType INT, @SdatNoUnitTypeConflict INT, @MACondoNoUnitRows INT,
    @SdatCondoNoUnitRows INT,
        @FlaggedThisRun INT, @FlaggedInDb INT, @CondoRoots INT, @CondoNoUnit INT, @CondoBlankUnit INT,
        @MACondoNoUnit INT, @MACondoBlankUnit INT;
SELECT @SdatWithUnit = SUM(CASE WHEN CondoUnit IS NOT NULL THEN 1 ELSE 0 END),
    @SdatNoUnit = SUM(CASE WHEN CondoUnit IS NULL THEN 1 ELSE 0 END),
    @SdatNoUnitReview = SUM(CASE WHEN CondoUnit IS NULL AND IsValid = 0 THEN 1 ELSE 0 END),
    @SdatNoUnitMA = SUM(CASE WHEN CondoUnit IS NULL AND IsValid = 1 AND CondoUnitNull = 0
        AND IsAddressMatchedUnit = 0 AND ISNULL(SdatMatchMethod, '') <> 'MA_ADDRESS_TYPE' THEN 1 ELSE 0 END),
    @SdatNoUnitCNumber = SUM(CASE WHEN CondoUnit IS NULL AND IsAddressMatchedUnit = 1 THEN 1 ELSE 0 END),
    @SdatNoUnitMAType = SUM(CASE WHEN CondoUnit IS NULL AND IsValid = 1 AND SdatMatchMethod = 'MA_ADDRESS_TYPE' THEN 1 ELSE 0 END),
    @SdatNoUnitFlagged = SUM(CONVERT(INT, CondoUnitNull)),
    @SdatNoUnitTypeConflict = SUM(CASE WHEN CondoUnitNull = 1 AND SdatMatchMethod = 'MA_ADDRESS_TYPE_CONFLICT' THEN 1 ELSE 0 END),
    @SdatCondoNoUnitRows = SUM(CASE WHEN IsValid = 1 AND CondoWithoutUnit = 1 THEN 1 ELSE 0 END)
FROM #Stage WHERE SourceSystem = N'KDAT';
SET @MACondoNoUnitRows = (SELECT COUNT(*) FROM #Stage WHERE SourceSystem = N'ADDRESS_MASTER' AND IsValid = 1 AND CondoWithoutUnit = 1);
SELECT @FlaggedThisRun = COUNT(DISTINCT pm.UPRID)
FROM #ParentMap pm INNER JOIN #ParentGroup g ON g.GroupKey = pm.GroupKey
WHERE pm.PathType = N'PROPERTY' AND g.CondoUnitInd = 1;
SELECT @FlaggedInDb = COUNT(*) FROM dbo.PROPERTY WHERE CondoUnitInd = 1;
IF OBJECT_ID('tempdb..#CondoCheck') IS NOT NULL DROP TABLE #CondoCheck;
SELECT c.UPRID, u.AccountNumber,
    NumberedUnits = SUM(CASE WHEN un.UnitNumber IS NOT NULL THEN 1 ELSE 0 END),
    BlankUnits = SUM(CASE WHEN un.UnitID IS NOT NULL AND un.UnitNumber IS NULL THEN 1 ELSE 0 END),
    FromMA = CONVERT(BIT, 0)
INTO #CondoCheck
FROM dbo.CONDO c
INNER JOIN dbo.UPR u ON u.UPRID = c.UPRID
LEFT JOIN dbo.UPR_CLOSURE cl ON cl.AncestorUPRID = c.UPRID
LEFT JOIN dbo.UNIT un ON un.UPRID = cl.DescendantUPRID
GROUP BY c.UPRID, u.AccountNumber;
/* R17: split by MA Condos (an MA record is linked below them) and SDAT-only Condos.
   R19: both are expected to have unit numbers only; a blank Unit left under a Condo
   by an earlier load is counted here and sent to review. */
UPDATE k SET FromMA = 1
FROM #CondoCheck k
WHERE EXISTS (SELECT 1 FROM dbo.UPR_CLOSURE cl
              INNER JOIN dbo.EXTERNAL_IDENTIFIER_XREF x ON x.UPRID = cl.DescendantUPRID
              WHERE cl.AncestorUPRID = k.UPRID AND x.SourceSystem = N'ADDRESS_MASTER');
SELECT @CondoRoots = COUNT(*),
    @CondoNoUnit = ISNULL(SUM(CASE WHEN FromMA = 0 AND NumberedUnits = 0 THEN 1 ELSE 0 END), 0),
    @CondoBlankUnit = ISNULL(SUM(CASE WHEN FromMA = 0 THEN BlankUnits ELSE 0 END), 0),
    @MACondoNoUnit = ISNULL(SUM(CASE WHEN FromMA = 1 AND NumberedUnits = 0 THEN 1 ELSE 0 END), 0),
    @MACondoBlankUnit = ISNULL(SUM(CASE WHEN FromMA = 1 THEN BlankUnits ELSE 0 END), 0)
FROM #CondoCheck;

SELECT [Order], Section, Metric, [Value]
FROM (VALUES
    ( 1, N'Run',     N'Audit RunID',                     CONVERT(NVARCHAR(36), @AuditRunID)),
    ( 2, N'Run',     N'Status',                          N'COMPLETED'),
    ( 3, N'Run',     N'Started',                         CONVERT(NVARCHAR(30), @BatchStart, 120)),
    ( 4, N'Run',     N'Elapsed seconds',                 CONVERT(NVARCHAR(20), DATEDIFF(SECOND, @BatchStart, SYSDATETIME()))),
    ( 5, N'Source',  N'MA rows read',                    CONVERT(NVARCHAR(20), @MARead)),
    ( 6, N'Source',  N'SDAT rows read',                  CONVERT(NVARCHAR(20), @SDATRead)),
    ( 7, N'Source',  N'Stage rows',                      CONVERT(NVARCHAR(20), @StageRows)),
    ( 8, N'Source',  N'Valid loadable rows',             CONVERT(NVARCHAR(20), @ValidRows)),
    ( 9, N'Source',  N'Invalid rows',                    CONVERT(NVARCHAR(20), @InvalidRows)),
    (10, N'Source',  N'Review_Q inserted',               CONVERT(NVARCHAR(20), @ReviewInserted)),
    (11, N'Groups',  N'COMPLEX groups',                  CONVERT(NVARCHAR(20), @ComplexGroups)),
    (12, N'Groups',  N'PROPERTY groups',                 CONVERT(NVARCHAR(20), @PropertyGroups)),
    (13, N'Groups',  N'CONDO groups',                    CONVERT(NVARCHAR(20), @CondoGroups)),
    (14, N'Written', N'New parent UPRs',                 CONVERT(NVARCHAR(20), @ParentInserted)),
    (15, N'Written', N'COMPLEX inserted',                CONVERT(NVARCHAR(20), @ComplexInserted)),
    (16, N'Written', N'PROPERTY inserted',               CONVERT(NVARCHAR(20), @PropertyInserted)),
    (17, N'Written', N'CONDO inserted',                  CONVERT(NVARCHAR(20), @CondoInserted)),
    (18, N'Written', N'Building UPRs (new this run)',    CONVERT(NVARCHAR(20), @BuildingInserted)),
    (19, N'Written', N'UNIT rows inserted',              CONVERT(NVARCHAR(20), @UnitInserted)),
    (20, N'Written', N'ADDRESS rows inserted',           CONVERT(NVARCHAR(20), @AddressInserted)),
    (21, N'Written', N'CONTACT rows inserted',           CONVERT(NVARCHAR(20), @ContactInserted)),
    (22, N'Written', N'UPR_CONTACT rows inserted',       CONVERT(NVARCHAR(20), @UPRContactInserted)),
    (23, N'Written', N'XREF inserted',                   CONVERT(NVARCHAR(20), @XrefInserted)),
    (24, N'Written', N'UPR_CLOSURE rows (total)',        CONVERT(NVARCHAR(20), @ClosureRows)),
    (25, N'Written', N'StatusHistory inserted',          CONVERT(NVARCHAR(20), @StatusHistInserted)),
    (26, N'Written', N'UPR rows inserted', CONVERT(NVARCHAR(30),@UPRRowsInserted)),
    (27, N'Written', N'UPR rows updated', CONVERT(NVARCHAR(30),@UPRRowsUpdated)),
    (28, N'Written', N'UPR rows deleted', CONVERT(NVARCHAR(30),@UPRRowsDeleted)),
    (29, N'Written', N'Distinct UPR records inserted or updated', CONVERT(NVARCHAR(30),@UPRDistinctWritten)),
    (30, N'Audit', N'Row audit entries written', CONVERT(NVARCHAR(30),@AuditRowsWritten)),
    (31, N'Audit', N'Batch audit entries written', CONVERT(NVARCHAR(30),@AuditInserted)),
    (32, N'Database', N'UPR records after load', CONVERT(NVARCHAR(30),@UPRTotalAfterLoad)),
    (33, N'Written', N'Existing Condo units reparented', CONVERT(NVARCHAR(20),@CondoUnitsReparented)),
    (34, N'C Number', N'C Number groups (MultiFamily)',     CONVERT(NVARCHAR(20),@CNumberGroups)),
    (35, N'C Number', N'Candidate Buildings',               CONVERT(NVARCHAR(20),@CNumberBuildings)),
    (36, N'C Number', N'Validated Buildings',               CONVERT(NVARCHAR(20),@CNumberBuildingsValidated)),
    (37, N'C Number', N'SDAT rows at candidate addresses',  CONVERT(NVARCHAR(20),@CNumberSdatMatched)),
    (38, N'C Number', N'SDAT condo rows assigned as Units', CONVERT(NVARCHAR(20),@CNumberSdatAssigned)),
    (39, N'C Number', N'Existing Units given SDAT account', CONVERT(NVARCHAR(20),@UnitAccountsSet)),
    (40, N'C Number', N'Unit owner contacts linked',        CONVERT(NVARCHAR(20),@UnitOwnerContacts)),
    (41, N'CondoUnit', N'SDAT rows with a CondoUnit', CONVERT(NVARCHAR(20),@SdatWithUnit)),
    (42, N'CondoUnit', N'SDAT rows without a CondoUnit', CONVERT(NVARCHAR(20),@SdatNoUnit)),
    (43, N'CondoUnit', N'  of these: rejected to Review_Q', CONVERT(NVARCHAR(20),@SdatNoUnitReview)),
    (44, N'CondoUnit', N'  of these: account in MA, follow MA (not flagged)', CONVERT(NVARCHAR(20),@SdatNoUnitMA)),
    (45, N'CondoUnit', N'  of these: account not in MA, at a C Number Building address: Unit, not flagged', CONVERT(NVARCHAR(20),@SdatNoUnitCNumber)),
    (46, N'CondoUnit', N'  of these: account not in MA, type from the MA record at the same address: Property, not flagged', CONVERT(NVARCHAR(20),@SdatNoUnitMAType)),
    (47, N'CondoUnit', N'  of these: account not in MA, loaded as flagged Property', CONVERT(NVARCHAR(20),@SdatNoUnitFlagged)),
    (48, N'CondoUnit', N'    of which: MA records at the same address differ in type', CONVERT(NVARCHAR(20),@SdatNoUnitTypeConflict)),
    (49, N'CondoUnit', N'MA Condo rows without a unit number, loaded as Property', CONVERT(NVARCHAR(20),@MACondoNoUnitRows)),
    (50, N'CondoUnit', N'SDAT rows on an MA Condo without CondoUnit, loaded as Property', CONVERT(NVARCHAR(20),@SdatCondoNoUnitRows)),
    (51, N'CondoUnit', N'Flagged Properties touched by this run', CONVERT(NVARCHAR(20),@FlaggedThisRun)),
    (52, N'CondoUnit', N'Flagged Properties in database', CONVERT(NVARCHAR(20),@FlaggedInDb)),
    (53, N'CondoUnit', N'Flag set or cleared, or UNKNWN type set from MA, on existing Properties', CONVERT(NVARCHAR(20),@CondoFlagChanged)),
    (54, N'CondoUnit', N'Existing Condos converted to Property (no unit numbers)', CONVERT(NVARCHAR(20),@CondoToProperty)),
    (55, N'CondoUnit', N'Properties converted to Condo (unit number now present)', CONVERT(NVARCHAR(20),@PropertyToCondo)),
    (56, N'CondoUnit', N'Type changes sent to review', CONVERT(NVARCHAR(20),@ReclassifyReview)),
    (57, N'Groups', N'Other parent-type changes sent to review', CONVERT(NVARCHAR(20),@TypeChangeReview)),
    (58, N'Condo check', N'Condo records in database', CONVERT(NVARCHAR(20),@CondoRoots)),
    (59, N'Condo check', N'SDAT-only Condos without a numbered Unit (expected 0)', CONVERT(NVARCHAR(20),@CondoNoUnit)),
    (60, N'Condo check', N'SDAT-only Condo Units without a unit number (expected 0)', CONVERT(NVARCHAR(20),@CondoBlankUnit)),
    (61, N'Condo check', N'MA Condos without a numbered Unit (expected 0)', CONVERT(NVARCHAR(20),@MACondoNoUnit)),
    (62, N'Condo check', N'MA Condo Units without a unit number (expected 0)', CONVERT(NVARCHAR(20),@MACondoBlankUnit))
) v([Order], Section, Metric, [Value])
ORDER BY [Order];

/* Where the incoming rows went, and why rows were sent to review. */
SELECT s.SourceSystem, s.PathType,
    CASE WHEN s.IsValid = 1 THEN N'Loaded' ELSE N'Review' END AS Outcome,
    COALESCE(s.ReviewReason, N'') AS ReviewReason, COUNT(*) AS SourceRows
FROM #Stage s
GROUP BY s.SourceSystem, s.PathType, s.IsValid, s.ReviewReason
ORDER BY s.SourceSystem, Outcome, s.PathType, ReviewReason;

/* R16: statistics of the flagged records (SDAT rows without CondoUnit on accounts not in MA). */
SELECT N'CondoUnitInd = 1' AS RecordKind, v.Breakdown, v.Item, COUNT(*) AS SDATRows
FROM #Stage s
CROSS APPLY (VALUES
    (1, N'ZIP / City', ISNULL(LEFT(s.ZipCode, 5), N'(no ZIP)') + N' ' + ISNULL(s.City, N'(no city)')),
    (2, N'SDAT DwellingUnits', CASE WHEN s.DwellingUnits IS NULL THEN N'(none)' WHEN s.DwellingUnits <= 0 THEN N'0'
        WHEN s.DwellingUnits = 1 THEN N'1' ELSE N'2 or more' END),
    (3, N'Street address in MA', CASE WHEN EXISTS (SELECT 1 FROM #Stage ma WHERE ma.SourceSystem = N'ADDRESS_MASTER'
            AND ma.IsValid = 1 AND ma.NormalizedStreetAddress = s.NormalizedStreetAddress)
        THEN N'Yes, under another account' ELSE N'No' END),
    (4, N'Owner name', CASE WHEN s.OwnerName IS NULL THEN N'Missing' ELSE N'Present' END),
    (5, N'Parcel', CASE WHEN s.ParcelID IS NULL THEN N'Missing' ELSE N'Present' END)
) v(Seq, Breakdown, Item)
WHERE s.CondoUnitNull = 1
GROUP BY v.Seq, v.Breakdown, v.Item
ORDER BY v.Seq, SDATRows DESC, v.Item;
/* Condos with a missing unit number: expected none. R19: an MA Condo row without
   a unit number is a Property, so an MA one listed here was loaded by an earlier
   release as a blank Unit of a Condo that also has numbered Units (sent to review). */
SELECT TOP (500) CASE WHEN FromMA = 0 THEN N'SDAT-only Condo without unit number'
        ELSE N'MA Condo with a blank Unit (earlier load; see review)' END AS Issue,
    UPRID, AccountNumber, NumberedUnits, BlankUnits
FROM #CondoCheck WHERE NumberedUnits = 0 OR BlankUnits > 0 ORDER BY FromMA, UPRID;

/* R15: how SDAT rows on accounts that MA also has were placed. */
SELECT N'SDAT row on an MA account' AS RecordKind, s.SdatMatchMethod AS MatchMethod,
    MIN(s.ClassificationReason) AS Meaning, COUNT(*) AS [Rows]
FROM #Stage s
WHERE s.SourceSystem = N'KDAT' AND s.SdatMatchMethod IS NOT NULL
GROUP BY s.SdatMatchMethod
ORDER BY MIN(CASE s.SdatMatchMethod WHEN 'FULL_ADDRESS' THEN 0 WHEN 'STREET_ADDRESS' THEN 1
    WHEN 'MA_CONDO' THEN 2 WHEN 'STREET_SPELLING' THEN 3 WHEN 'ACCOUNT_ONLY' THEN 4 ELSE 5 END);

IF @ShowReviewDetail = 1
BEGIN
    /* REVIEW_DETAIL_BEGIN: every row sent to Review_Q, with its source record ID
       (Review_Q itself has no source record column) and the exact reason. */
    SELECT s.SourceSystem, s.SourceRecordID, s.AccountNumber,
        COALESCE(s.ReviewReason, N'OTHER') AS ReviewReason,
        s.ClassificationReason AS Detail,
        s.StreetNumber, s.StreetName, s.StreetType, s.City, s.ZipCode, s.CondoUnit,
        s.NormalizedFullAddress
    FROM #Stage s
    WHERE s.IsValid = 0
    ORDER BY s.SourceSystem, s.ReviewReason, s.AccountNumber, s.SourceRecordID;
    /* REVIEW_DETAIL_END */
    /* SDAT rows loaded by an R15 rule that did not match the MA address exactly. */
    SELECT s.SourceSystem, s.SourceRecordID, s.AccountNumber, s.SdatMatchMethod AS MatchMethod,
        COALESCE(s.SourceFullAddress, s.NormalizedFullAddress) AS SDATAddress,
        CASE WHEN s.SourceFullAddress IS NOT NULL THEN s.NormalizedFullAddress END AS JoinedMAAddress,
        s.PathType, s.ClassificationReason AS Detail
    FROM #Stage s
    WHERE s.SourceSystem = N'KDAT' AND s.SdatMatchMethod IN ('STREET_SPELLING', 'ACCOUNT_ONLY', 'OWN_PROPERTY')
    ORDER BY s.SdatMatchMethod, s.AccountNumber, s.SourceRecordID;
END;

/* Counts belong to this session's captured changes, never a global ID range. */
SELECT TableName,RowsInserted,RowsUpdated,RowsDeleted FROM #AuditCounts ORDER BY TableName;
SELECT @SummaryAuditID AS BatchAuditID,@AuditRowsWritten AS RowAuditEntriesWritten,
       @AuditInserted AS BatchAuditEntriesWritten,@AuditRunID AS RunID,
       COALESCE((SELECT MIN(AuditID) FROM #PersistedAuditIDs),@SummaryAuditID) AS FirstAuditID,
       @SummaryAuditID AS LastAuditID;

IF @ShowCNumberReview = 1
BEGIN
    PRINT N'C Number review - candidate Buildings and SDAT condo address matches';
    /* Outcome counts: what each rule decided. */
    SELECT N'Candidate Building' AS RecordKind, ValidationStatus AS Outcome, COUNT(*) AS [Rows]
    FROM #CNumberBuilding GROUP BY ValidationStatus
    UNION ALL
    SELECT N'SDAT row at candidate address', Outcome, COUNT(*)
    FROM #CNumberSdatMatch GROUP BY Outcome
    ORDER BY RecordKind, Outcome;

    /* Every candidate Building, including the evidence used to validate it. */
    SELECT b.CNumber, b.PathType, b.NormalizedStreetAddress AS StreetAddress,
        b.BuildingAddress, b.ValidationStatus, b.MARows, b.ZipCount,
        b.FullAddressVariants, b.CoordinatePairs, b.SDATUnitsAssigned
    FROM #CNumberBuilding b
    ORDER BY b.CNumber, b.NormalizedStreetAddress;

    /* SDAT rows that matched a candidate address but were not placed under it. */
    SELECT sd.SourceRecordID AS SDATRecordID, sd.AccountNumber AS SDATAccount,
        sd.CondoUnit, sd.NormalizedFullAddress AS SDATAddress, m.CNumber,
        m.CandidateBuildings, m.ValidatedBuildings, m.Outcome
    FROM #CNumberSdatMatch m
    INNER JOIN #Stage sd ON sd.StageKey = m.StageKey
    WHERE m.Outcome <> 'ASSIGNED'
    ORDER BY m.CNumber, sd.NormalizedFullAddress, sd.CondoUnit;

    /* Building-identification evidence: different MA street addresses in one
       C Number that share an identical coordinate pair (possible single
       physical building with several entrances). Reported only. */
    SELECT s.CNumber, s.XCoordinate, s.YCoordinate,
        COUNT(DISTINCT s.NormalizedStreetAddress) AS StreetAddresses,
        MIN(s.NormalizedStreetAddress) AS FirstStreetAddress,
        MAX(s.NormalizedStreetAddress) AS LastStreetAddress
    FROM #Stage s
    WHERE s.CNumber IS NOT NULL AND s.XCoordinate IS NOT NULL AND s.YCoordinate IS NOT NULL
    GROUP BY s.CNumber, s.XCoordinate, s.YCoordinate
    HAVING COUNT(DISTINCT s.NormalizedStreetAddress) > 1
    ORDER BY s.CNumber, s.XCoordinate, s.YCoordinate;
END;

IF @ShowDetailResults = 1
BEGIN
    PRINT N'Staging classification - MA account decisions and source-row routing';
    SELECT RunID = @AuditRunID, s.SourceSystem, s.SourceRecordID, s.AccountNumber,
        s.RawPropertyType, s.PropertyType AS EffectivePropertyType,
        s.NormalizedFullAddress, s.UnitNumber, s.CondoUnit,
        a.MARowCount, a.ValidMARowCount, s.DistinctAddrOnAccount AS MAStreetAddressCount,
        s.PathType, s.GroupKey, s.IsValid, s.ReviewReason, s.ClassificationReason,
        s.CNumber, s.IsAddressMatchedUnit, s.SourceFullAddress
    FROM #Stage s LEFT JOIN #AcctAddrCnt a ON a.AccountNumber = s.AccountNumber
    ORDER BY s.AccountNumber, s.SourceSystem, s.SourceRecordID;

    DECLARE @AuditDetailSql NVARCHAR(MAX)=N'SELECT a.AuditID,a.UPRID,e.EntityName AS TableName,
        a.EntityRecordID,a.OperationType,a.UpdatedBy,a.LastUpdated,a.OldValues,a.'+QUOTENAME(@AuditNewColumn)+N' AS NewValue
        FROM #PersistedAuditIDs p JOIN dbo.AuditLog a ON a.AuditID=p.AuditID
        JOIN #AuditEntityMap e ON e.EntityID=a.EntityNameID ORDER BY a.AuditID;';
    EXEC sys.sp_executesql @AuditDetailSql;

END;

END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrNum INT = ERROR_NUMBER();
    DECLARE @ErrLine INT = ERROR_LINE();
    DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
    DECLARE @ErrProcedure NVARCHAR(128) = ERROR_PROCEDURE();
    SELECT @ErrNum AS ErrorNumber,@ErrProcedure AS ErrorProcedure,@ErrLine AS ErrorLine,
        @SummaryEntityID AS SummaryEntityID,@ErrMsg AS ErrorMessage;
    EXEC sys.sp_set_session_context @key = N'UPR_AuditRunID', @value = @PreviousAuditRun;
    PRINT N'*** UPR hierarchical load FAILED ***';
    PRINT N'Error ' + CONVERT(NVARCHAR(20), @ErrNum)
        + N' at line ' + CONVERT(NVARCHAR(20), @ErrLine)
        + N': ' + @ErrMsg;
    THROW;
END CATCH;
GO
/* Clear the layout-check stop for this connection. */
SET NOEXEC OFF;
GO
