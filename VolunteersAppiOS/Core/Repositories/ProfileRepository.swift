import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage

final class ProfileRepository {
    private let db = Firestore.firestore()
    private let storage = Storage.storage()

    private func assertCurrentUser(uid: String) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1000,
                userInfo: [NSLocalizedDescriptionKey: "User session unavailable."]
            )
        }
        let authed = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authed.isEmpty else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "Please log in again."]
            )
        }
        guard authed == cleanUid else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1002,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch. Please sign in again."]
            )
        }
    }

    func fetchProfile(uid: String, preferServer: Bool = false) async throws -> UserProfileRecord {
        let snapshot: DocumentSnapshot
        if preferServer {
            snapshot = try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .getDocument(source: .server)
        } else {
            snapshot = try await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument()
        }
        let data = snapshot.data() ?? [:]

        return UserProfileRecord(
            uid: uid,
            email: (data["email"] as? String) ?? "",
            name: (data["name"] as? String) ?? "",
            username: (data["username"] as? String) ?? "",
            phoneNumber: (data["phoneNumber"] as? String) ?? "",
            country: CountryDirectory.canonicalGlobalCountry(from: data["country"] as? String)
                ?? CountryDirectory.canonicalGlobalCountry(from: data["countryCode"] as? String)
                ?? CountryDirectory.localizedCountryName(forRegionCode: data["countryCode"] as? String)
                ?? ((data["country"] as? String) ?? ""),
            profileImageUrl: data["profileImageUrl"] as? String,
            role: ((data["role"] as? String) ?? (data["userRole"] as? String) ?? "").lowercased(),
            isEmailVerified: (data["emailVerified"] as? Bool) ?? false
        )
    }

    func saveProfile(
        uid: String,
        name: String,
        username: String,
        phoneNumber: String,
        country: String
    ) async throws {
        try assertCurrentUser(uid: uid)

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanName.count > 60 {
            throw NSError(
                domain: "ProfileRepository",
                code: 1004,
                userInfo: [NSLocalizedDescriptionKey: "Name is too long."]
            )
        }

        let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanUsername.count > 32 {
            throw NSError(
                domain: "ProfileRepository",
                code: 1005,
                userInfo: [NSLocalizedDescriptionKey: "Username is too long."]
            )
        }

        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPhone: String
        if cleanPhone.isEmpty {
            normalizedPhone = ""
        } else if let normalized = AuthPhoneNumber.normalizeForStorage(cleanPhone) {
            normalizedPhone = normalized
        } else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1003,
                userInfo: [NSLocalizedDescriptionKey: AuthPhoneNumber.validationMessage()]
            )
        }

        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let canonicalCountry = CountryDirectory.canonicalGlobalCountry(from: cleanCountry) else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1008,
                userInfo: [NSLocalizedDescriptionKey: "Select a supported country."]
            )
        }
        let countryCode = CountryDirectory.regionCode(forCountryName: canonicalCountry) ?? ""

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .setData(
                [
                    "name": cleanName,
                    "username": cleanUsername,
                    "phoneNumber": normalizedPhone,
                    "country": canonicalCountry,
                    "countryCode": countryCode,
                    "updatedAt": FieldValue.serverTimestamp()
                ],
                merge: true
            )
    }

    func uploadProfileImage(uid: String, jpegData: Data) async throws -> String {
        try assertCurrentUser(uid: uid)
        try await AppCheckPreflight.ensureTokenReady()

        let maxBytes = 2_500_000 // ~2.5MB
        guard !jpegData.isEmpty else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1006,
                userInfo: [NSLocalizedDescriptionKey: "Selected image is empty."]
            )
        }
        guard jpegData.count <= maxBytes else {
            throw NSError(
                domain: "ProfileRepository",
                code: 1007,
                userInfo: [NSLocalizedDescriptionKey: "Image is too large. Please choose a smaller photo."]
            )
        }

        let path = "\(StorageFolder.profileImages.rawValue)/\(uid)/\(UUID().uuidString).jpg"
        let ref = storage.reference().child(path)

        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ref.putData(jpegData, metadata: metadata) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        let downloadUrl: URL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            ref.downloadURL { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: NSError(domain: "ProfileRepository", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing download URL"]))
                }
            }
        }

        let url = downloadUrl.absoluteString
        try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .setData(
                [
                    "profileImageUrl": url,
                    "updatedAt": FieldValue.serverTimestamp()
                ],
                merge: true
            )
        return url
    }
}
