import type { AppRole } from "./roles.js";
import type {
  BoundaryConfidenceLevel,
  BoundaryStatusType,
  BoundaryVerificationStatus,
  GeographyApprovalAction,
  GeographySourceType,
} from "./statuses.js";

export interface GeographySourceRecord {
  id: string;
  sourceName: string;
  publishingAuthority: string;
  sourceType: GeographySourceType;
  sourceUrl: string | null;
  publicationDate: string | null;
  downloadedAt: string | null;
  documentVersion: string | null;
  fileHash: string | null;
  isOfficial: boolean;
  limitations: string | null;
  notes: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface WardGovernanceRecord {
  id: string;
  wardCode: string;
  wardNumber: number | null;
  wardNameEn: string;
  wardNameTe: string | null;
  officialName: string | null;
  zoneName: string | null;
  description: string | null;
  northBoundary: string | null;
  southBoundary: string | null;
  eastBoundary: string | null;
  westBoundary: string | null;
  delimitationVersion: string | null;
  geographySource: string;
  sourceId: string | null;
  boundaryStatus: BoundaryStatusType;
  verificationStatus: BoundaryVerificationStatus;
  isAuthoritative: boolean;
  isActive: boolean;
  activeBoundaryVersionId: string | null;
  missingGeometry: boolean;
  updatedAt: string;
}

export interface WardBoundaryVersionRecord {
  id: string;
  wardId: string;
  versionNumber: number;
  boundaryStatus: BoundaryStatusType;
  verificationStatus: BoundaryVerificationStatus;
  isAuthoritative: boolean;
  sourceId: string | null;
  sourceType: GeographySourceType;
  sourceDocument: string | null;
  sourceUrl: string | null;
  sourceDate: string | null;
  digitizationMethod: string | null;
  positionalAccuracyM: number | null;
  confidenceLevel: BoundaryConfidenceLevel | null;
  validationReport: Record<string, unknown>;
  createdAt: string;
  reviewedAt: string | null;
  approvedAt: string | null;
}

export interface GeographyApprovalRecord {
  id: string;
  wardBoundaryVersionId: string;
  wardId: string;
  action: GeographyApprovalAction;
  previousStatus: BoundaryVerificationStatus | null;
  newStatus: BoundaryVerificationStatus;
  reviewerId: string | null;
  reviewerRole: AppRole | null;
  notes: string | null;
  createdAt: string;
}

export function isOfficialBoundaryConfirmed(
  verificationStatus: BoundaryVerificationStatus,
  boundaryStatus: BoundaryStatusType,
  isAuthoritative: boolean
): boolean {
  return (
    isAuthoritative &&
    boundaryStatus === "verified_official" &&
    verificationStatus === "municipally_approved"
  );
}
