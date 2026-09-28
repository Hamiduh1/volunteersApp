import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage

final class JobsRepository {
    private let db = Firestore.firestore()
    private let storage = Storage.storage()

    func fetchJobs(limit: Int = 50) async throws -> [JobRecord] {
        let snapshot = try await db.collection(FirestoreCollection.jobs.rawValue)
            // Filtered client-side to support legacy job documents without a composite index.
            // Read a wider window so closed records do not crowd current openings out of the list.
            .limit(to: max(limit * 3, 150))
            .getDocuments()
        let jobs: [JobRecord] = snapshot.documents.compactMap { doc -> JobRecord? in
            guard let job = try? doc.data(as: JobRecord.self), Self.isAcceptingApplications(job) else {
                return nil
            }
            return job
        }
        return jobs.sorted {
            let leftDate = $0.postedDate?.dateValue() ?? .distantPast
            let rightDate = $1.postedDate?.dateValue() ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return ($0.title ?? "") < ($1.title ?? "")
        }
        .prefix(limit)
        .map { $0 }
    }

    func hasApplied(jobId: String, uid: String) async throws -> Bool {
        let normalizedJobId = normalizeDocumentId(jobId)
        guard !normalizedJobId.isEmpty else { return false }

        let rootIds = [
            "\(normalizedJobId)_\(uid)", // Android canonical
            "\(uid)_\(normalizedJobId)"  // legacy iOS fallback
        ]
        for rootId in rootIds {
            do {
                let rootSnap = try await db.collection(FirestoreCollection.applications.rawValue)
                    .document(rootId)
                    .getDocument()
                if rootSnap.exists { return true }
            } catch {
                if !isPermissionDenied(error) {
                    throw error
                }
            }
        }

        do {
            let subSnap = try await db.collection(FirestoreCollection.jobs.rawValue)
                .document(normalizedJobId)
                .collection(FirestoreSubcollection.applications.rawValue)
                .document(uid)
                .getDocument()
            if subSnap.exists { return true }
        } catch {
            if !isPermissionDenied(error) {
                throw error
            }
        }

        return try await hasRootApplicationByQuery(jobId: normalizedJobId, uid: uid)
    }

    func fetchJob(jobId: String) async throws -> JobRecord? {
        let normalizedJobId = normalizeDocumentId(jobId)
        guard !normalizedJobId.isEmpty else { return nil }
        let snapshot = try await db.collection(FirestoreCollection.jobs.rawValue)
            .document(normalizedJobId)
            .getDocument()
        return try? snapshot.data(as: JobRecord.self)
    }

    func applyToJob(jobId: String, user: AppSessionUser, userName: String? = nil) async throws {
        let normalizedJobId = normalizeDocumentId(jobId)
        guard !normalizedJobId.isEmpty else { return }
        if try await hasApplied(jobId: normalizedJobId, uid: user.uid) {
            throw NSError(
                domain: "JobsRepository",
                code: 409,
                userInfo: [NSLocalizedDescriptionKey: "You have already applied for this job."]
            )
        }

        let jobRef = db.collection(FirestoreCollection.jobs.rawValue).document(normalizedJobId)
        let jobDoc = try await jobRef.getDocument()
        guard jobDoc.exists else {
            throw NSError(
                domain: "JobsRepository",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "This job is no longer available."]
            )
        }
        let jobData = jobDoc.data() ?? [:]
        guard let job = try? jobDoc.data(as: JobRecord.self) else {
            throw NSError(
                domain: "JobsRepository",
                code: 422,
                userInfo: [NSLocalizedDescriptionKey: "This job could not be loaded. Refresh and try again."]
            )
        }
        if let unavailableMessage = Self.applicationAvailabilityMessage(for: job) {
            throw NSError(
                domain: "JobsRepository",
                code: 410,
                userInfo: [NSLocalizedDescriptionKey: unavailableMessage]
            )
        }

        let employerUid = (jobData["employerUid"] as? String) ?? ""
        let employerId = (jobData["employerId"] as? String) ?? employerUid
        if !employerUid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           employerUid.trimmingCharacters(in: .whitespacesAndNewlines) == user.uid.trimmingCharacters(in: .whitespacesAndNewlines) {
            throw NSError(
                domain: "JobsRepository",
                code: 411,
                userInfo: [NSLocalizedDescriptionKey: "You cannot apply to your own job posting."]
            )
        }
        let jobTitle = (jobData["title"] as? String) ?? ""
        let roleTitle = (jobData["jobTitle"] as? String) ?? ""
        let orgName = (jobData["organizationName"] as? String) ?? (jobData["employerName"] as? String) ?? ""

        let rootId = "\(normalizedJobId)_\(user.uid)"
        let subCollectionId = user.uid
        let candidateVolunteerName = userName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let volunteerName = candidateVolunteerName.isEmpty
            ? (try await fetchVolunteerDisplayName(uid: user.uid))
            : candidateVolunteerName

        let payload: [String: Any] = [
            "applicationId": rootId,
            "jobId": normalizedJobId,
            "jobTitle": jobTitle,
            "roleTitle": roleTitle,
            "organizationName": orgName,
            "userId": user.uid,
            "volunteerUid": user.uid,
            "volunteerName": volunteerName,
            "volunteerEmail": user.email ?? "",
            "employerUid": employerUid,
            "employerId": employerId,
            "status": "pending",
            "appliedAt": FieldValue.serverTimestamp(),
            "appliedDate": FieldValue.serverTimestamp(),
            "lastUpdatedAt": FieldValue.serverTimestamp()
        ]

        let rootRef = db.collection(FirestoreCollection.applications.rawValue).document(rootId)
        let subRef = jobRef.collection(FirestoreSubcollection.applications.rawValue).document(user.uid)
        var subPayload = payload
        subPayload["applicationId"] = subCollectionId

        let batch = db.batch()
        batch.setData(payload, forDocument: rootRef, merge: true)
        batch.setData(subPayload, forDocument: subRef, merge: true)
        try await batch.commit()
    }

    /// Upload a PDF resume for an existing job application (root + `jobs/{jobId}/applications/{uid}`).
    func uploadJobApplicationResume(jobId: String, user: AppSessionUser, fileURL: URL) async throws {
        let normalizedJobId = normalizeDocumentId(jobId)
        guard !normalizedJobId.isEmpty else {
            throw NSError(
                domain: "JobsRepository",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid job."]
            )
        }
        let authed = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard authed == user.uid.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw NSError(
                domain: "JobsRepository",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch. Please sign in again."]
            )
        }
        guard try await hasApplied(jobId: normalizedJobId, uid: user.uid) else {
            throw NSError(
                domain: "JobsRepository",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Apply to this job before uploading a resume."]
            )
        }
        try await AppCheckPreflight.ensureTokenReady()

        let ext = fileURL.pathExtension.lowercased()
        guard ext == "pdf" else {
            throw NSError(
                domain: "JobsRepository",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Only PDF resumes are supported."]
            )
        }

        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { fileURL.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: fileURL)
        let maxBytes = 6_000_000
        guard !data.isEmpty, data.count <= maxBytes else {
            throw NSError(
                domain: "JobsRepository",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "Resume is empty or too large (max 6 MB)."]
            )
        }

        let lastComponent = fileURL.lastPathComponent
        let baseName = (lastComponent as NSString).deletingPathExtension
        let safeBase = String(baseName.replacingOccurrences(of: "/", with: "-").prefix(80))
        let storagePath = "job_resumes/\(normalizedJobId)/\(user.uid)/\(UUID().uuidString)-\(safeBase).pdf"

        let ref = storage.reference().child(storagePath)
        let meta = StorageMetadata()
        meta.contentType = "application/pdf"

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ref.putData(data, metadata: meta) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        let downloadURL: URL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            ref.downloadURL { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(
                        throwing: NSError(
                            domain: "JobsRepository",
                            code: -4,
                            userInfo: [NSLocalizedDescriptionKey: "Could not get download URL for resume."]
                        )
                    )
                }
            }
        }

        let patch: [String: Any] = [
            "resumeStoragePath": storagePath,
            "resumeDownloadUrl": downloadURL.absoluteString,
            "resumeFileName": lastComponent,
            "resumeUploadedAt": FieldValue.serverTimestamp(),
            "lastUpdatedAt": FieldValue.serverTimestamp()
        ]

        try await applyResumeMetadataPatch(jobId: normalizedJobId, uid: user.uid, patch: patch)
    }

    private func applyResumeMetadataPatch(jobId: String, uid: String, patch: [String: Any]) async throws {
        let jobRef = db.collection(FirestoreCollection.jobs.rawValue).document(jobId)
        let rootIds = ["\(jobId)_\(uid)", "\(uid)_\(jobId)"]
        var references: [DocumentReference] = []

        for rootId in rootIds {
            let rootRef = db.collection(FirestoreCollection.applications.rawValue).document(rootId)
            if let snap = try? await rootRef.getDocument(), snap.exists {
                references.append(rootRef)
            }
        }

        let subRef = jobRef.collection(FirestoreSubcollection.applications.rawValue).document(uid)
        if let subSnap = try? await subRef.getDocument(), subSnap.exists {
            references.append(subRef)
        }

        guard !references.isEmpty else {
            throw NSError(
                domain: "JobsRepository",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Application record not found to attach resume."]
            )
        }

        // The root and job-subcollection records are mirrors; never leave one updated without the other.
        let batch = db.batch()
        for reference in references {
            batch.setData(patch, forDocument: reference, merge: true)
        }
        try await batch.commit()
    }

    func fetchJobApplication(jobId: String, uid: String) async throws -> JobApplicationRecord? {
        let normalizedJobId = normalizeDocumentId(jobId)
        guard !normalizedJobId.isEmpty else { return nil }

        let rootIds = [
            "\(normalizedJobId)_\(uid)", // Android canonical
            "\(uid)_\(normalizedJobId)"  // legacy iOS fallback
        ]
        for rootId in rootIds {
            do {
                let rootSnap = try await db.collection(FirestoreCollection.applications.rawValue)
                    .document(rootId)
                    .getDocument()
                if rootSnap.exists, let app = try? rootSnap.data(as: JobApplicationRecord.self) {
                    return app
                }
            } catch {
                if !isPermissionDenied(error) {
                    throw error
                }
            }
        }

        if let fallbackRoot = try await fetchLatestRootApplication(jobId: normalizedJobId, uid: uid) {
            return fallbackRoot
        }

        let subSnap: DocumentSnapshot
        do {
            subSnap = try await db.collection(FirestoreCollection.jobs.rawValue)
                .document(normalizedJobId)
                .collection(FirestoreSubcollection.applications.rawValue)
                .document(uid)
                .getDocument()
        } catch {
            if isPermissionDenied(error) {
                return nil
            }
            throw error
        }
        guard subSnap.exists else { return nil }
        if let decoded = try? subSnap.data(as: JobApplicationRecord.self) {
            return decoded
        }

        let data = subSnap.data() ?? [:]
        return JobApplicationRecord(
            id: subSnap.documentID,
            applicationId: data.firstNonEmptyString(keys: ["applicationId", "id"]) ?? subSnap.documentID,
            jobId: data.firstNonEmptyString(keys: ["jobId"]) ?? normalizedJobId,
            jobTitle: data.firstNonEmptyString(keys: ["jobTitle", "title"]),
            userId: data.firstNonEmptyString(keys: ["userId", "volunteerUid", "volunteerId"]),
            volunteerUid: data.firstNonEmptyString(keys: ["volunteerUid", "userId", "volunteerId"]),
            volunteerName: data.firstNonEmptyString(keys: ["volunteerName", "name"]),
            volunteerEmail: data.firstNonEmptyString(keys: ["volunteerEmail", "email"]),
            employerUid: data.firstNonEmptyString(keys: ["employerUid", "employerId"]),
            employerId: data.firstNonEmptyString(keys: ["employerId", "employerUid"]),
            status: ApplicationStatus(rawValue: (data.firstNonEmptyString(keys: ["status"]) ?? "UNKNOWN").uppercased()) ?? .unknown,
            appliedAt: data.firstTimestamp(keys: ["appliedAt", "appliedDate", "createdAt", "timestamp"]),
            appliedDate: data.firstTimestamp(keys: ["appliedDate", "appliedAt", "createdAt", "timestamp"]),
            lastUpdatedAt: data.firstTimestamp(keys: ["lastUpdatedAt", "updatedAt"]),
            resumeStoragePath: data.firstNonEmptyString(keys: ["resumeStoragePath"]),
            resumeDownloadUrl: data.firstNonEmptyString(keys: ["resumeDownloadUrl", "resumeUrl"]),
            resumeFileName: data.firstNonEmptyString(keys: ["resumeFileName", "resumeFilename"]),
            resumeUploadedAt: data.firstTimestamp(keys: ["resumeUploadedAt"])
        )
    }

    private func hasRootApplicationByQuery(jobId: String, uid: String) async throws -> Bool {
        let queries: [Query] = [
            db.collection(FirestoreCollection.applications.rawValue)
                .whereField("userId", isEqualTo: uid)
                .limit(to: 120),
            db.collection(FirestoreCollection.applications.rawValue)
                .whereField("volunteerUid", isEqualTo: uid)
                .limit(to: 120),
            db.collection(FirestoreCollection.applications.rawValue)
                .whereField("volunteerId", isEqualTo: uid)
                .limit(to: 120)
        ]

        for query in queries {
            guard let snapshot = try? await query.getDocuments() else { continue }
            for doc in snapshot.documents {
                let normalized = normalizeDocumentId(doc.data().firstNonEmptyString(keys: ["jobId"]) ?? "")
                if normalized == jobId {
                    return true
                }
            }
        }
        return false
    }

    private func fetchLatestRootApplication(jobId: String, uid: String) async throws -> JobApplicationRecord? {
        let queries: [Query] = [
            db.collection(FirestoreCollection.applications.rawValue)
                .whereField("userId", isEqualTo: uid)
                .limit(to: 160),
            db.collection(FirestoreCollection.applications.rawValue)
                .whereField("volunteerUid", isEqualTo: uid)
                .limit(to: 160),
            db.collection(FirestoreCollection.applications.rawValue)
                .whereField("volunteerId", isEqualTo: uid)
                .limit(to: 160)
        ]

        var newest: QueryDocumentSnapshot?
        var newestDate = Date.distantPast

        for query in queries {
            guard let snapshot = try? await query.getDocuments() else { continue }
            for doc in snapshot.documents {
                let data = doc.data()
                let normalized = normalizeDocumentId(data.firstNonEmptyString(keys: ["jobId"]) ?? "")
                if normalized != jobId { continue }
                let candidateDate = data.firstDate(
                    keys: ["lastUpdatedAt", "updatedAt", "appliedAt", "appliedDate", "createdAt", "timestamp"]
                ) ?? .distantPast
                if newest == nil || candidateDate > newestDate {
                    newest = doc
                    newestDate = candidateDate
                }
            }
        }

        guard let newest else { return nil }
        if let decoded = try? newest.data(as: JobApplicationRecord.self) {
            return decoded
        }

        let data = newest.data()
        return JobApplicationRecord(
            id: newest.documentID,
            applicationId: data.firstNonEmptyString(keys: ["applicationId", "id"]) ?? newest.documentID,
            jobId: data.firstNonEmptyString(keys: ["jobId"]) ?? jobId,
            jobTitle: data.firstNonEmptyString(keys: ["jobTitle", "title"]),
            userId: data.firstNonEmptyString(keys: ["userId", "volunteerUid", "volunteerId"]),
            volunteerUid: data.firstNonEmptyString(keys: ["volunteerUid", "userId", "volunteerId"]),
            volunteerName: data.firstNonEmptyString(keys: ["volunteerName", "name"]),
            volunteerEmail: data.firstNonEmptyString(keys: ["volunteerEmail", "email"]),
            employerUid: data.firstNonEmptyString(keys: ["employerUid", "employerId"]),
            employerId: data.firstNonEmptyString(keys: ["employerId", "employerUid"]),
            status: ApplicationStatus(rawValue: (data.firstNonEmptyString(keys: ["status"]) ?? "UNKNOWN").uppercased()) ?? .unknown,
            appliedAt: data.firstTimestamp(keys: ["appliedAt", "appliedDate", "createdAt", "timestamp"]),
            appliedDate: data.firstTimestamp(keys: ["appliedDate", "appliedAt", "createdAt", "timestamp"]),
            lastUpdatedAt: data.firstTimestamp(keys: ["lastUpdatedAt", "updatedAt"]),
            resumeStoragePath: data.firstNonEmptyString(keys: ["resumeStoragePath"]),
            resumeDownloadUrl: data.firstNonEmptyString(keys: ["resumeDownloadUrl", "resumeUrl"]),
            resumeFileName: data.firstNonEmptyString(keys: ["resumeFileName", "resumeFilename"]),
            resumeUploadedAt: data.firstTimestamp(keys: ["resumeUploadedAt"])
        )
    }

    private func normalizeDocumentId(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let segments = trimmed.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !segments.isEmpty else { return "" }
        if let index = segments.firstIndex(of: FirestoreCollection.jobs.rawValue), segments.count > index + 1 {
            return segments[index + 1]
        }
        return segments.last ?? trimmed
    }

    private func fetchVolunteerDisplayName(uid: String) async throws -> String {
        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument()
        let data = userDoc.data() ?? [:]
        return data.firstNonEmptyString(keys: ["name", "username", "email"]) ?? "Volunteer"
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let text = (error as NSError).localizedDescription.lowercased()
        return text.contains("permission_denied")
            || text.contains("insufficient permissions")
            || text.contains("missing or insufficient permissions")
    }

    static func isAcceptingApplications(_ job: JobRecord, now: Date = .now) -> Bool {
        applicationAvailabilityMessage(for: job, now: now) == nil
    }

    static func applicationAvailabilityMessage(for job: JobRecord, now: Date = .now) -> String? {
        if job.isDeleted == true {
            return "This job is no longer available."
        }
        if job.isActive == false {
            return "This job is not accepting applications."
        }

        let status = (job.status ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if !["OPEN", "ACTIVE"].contains(status) {
            return "This job is closed for applications."
        }
        if let deadline = job.applicationDeadline?.dateValue(), deadline < now {
            return "The application deadline for this job has passed."
        }
        return nil
    }
}

private extension Dictionary where Key == String, Value == Any {
    func firstNonEmptyString(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    func firstTimestamp(keys: [String]) -> Timestamp? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp
            }
            if let date = self[key] as? Date {
                return Timestamp(date: date)
            }
            if let number = self[key] as? NSNumber {
                let raw = number.doubleValue
                if raw > 1_000_000_000_000 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw / 1000.0))
                }
                if raw > 0 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw))
                }
            }
        }
        return nil
    }

    func firstDate(keys: [String]) -> Date? {
        firstTimestamp(keys: keys)?.dateValue()
    }
}
