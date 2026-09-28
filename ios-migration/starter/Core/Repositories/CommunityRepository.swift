import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage

final class CommunityRepository {
    private let db = Firestore.firestore()
    private let storage = Storage.storage()

    func fetchUserLocation(uid: String) async throws -> (Double, Double)? {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return nil }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .getDocument()
        let data = snapshot.data() ?? [:]

        if let geoPoint = data["geoPoint"] as? GeoPoint {
            return (geoPoint.latitude, geoPoint.longitude)
        }

        let lat = data["latitude"] as? Double
        let lng = data["longitude"] as? Double
        if let lat, let lng {
            return (lat, lng)
        }

        return nil
    }

    func fetchMindLoomPosts(limit: Int = 120) async throws -> [MindLoomPostRecord] {
        do {
            let snapshot = try await db.collectionGroup(FirestoreCollectionGroup.jokes.rawValue)
                .order(by: "timestamp", descending: true)
                .limit(to: limit)
                .getDocuments()

            return snapshot.documents.compactMap { doc in
                let data = doc.data()
                guard isActiveCommunityDoc(data) else { return nil }
                return try? doc.data(as: MindLoomPostRecord.self)
            }
        } catch {
            // Some backends allow direct per-user jokes reads but block collectionGroup("jokes").
            // Fallback keeps MindLoom feed usable while rules are being aligned.
            guard isPermissionDenied(error),
                  let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
                  !currentUid.isEmpty else {
                throw error
            }

            let followingIds = (try? await fetchFollowingIds(currentUid: currentUid)) ?? []
            var authorIds = Set(followingIds)
            authorIds.insert(currentUid)

            if authorIds.isEmpty {
                return []
            }

            let perAuthorLimit = max(12, min(40, limit / max(authorIds.count, 1) + 4))
            var merged: [MindLoomPostRecord] = []

            for authorId in authorIds {
                if let posts = try? await fetchMindLoomPosts(authorId: authorId, limit: perAuthorLimit) {
                    merged.append(contentsOf: posts)
                }
            }

            let deduped = dedupeMindLoomPosts(merged)
            return Array(
                deduped.sorted {
                    let left = $0.timestamp?.dateValue() ?? .distantPast
                    let right = $1.timestamp?.dateValue() ?? .distantPast
                    return left > right
                }
                .prefix(limit)
            )
        }
    }

    func fetchMindLoomPosts(authorId: String, limit: Int = 120) async throws -> [MindLoomPostRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard isActiveCommunityDoc(data) else { return nil }
            return try? doc.data(as: MindLoomPostRecord.self)
        }
    }

    func updateMindLoomPost(authorUid: String, postId: String, newText: String) async throws {
        let cleanAuthorUid = authorUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorUid.isEmpty, !cleanPostId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9020,
                userInfo: [NSLocalizedDescriptionKey: "Post reference is missing."]
            )
        }
        guard !cleanText.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9021,
                userInfo: [NSLocalizedDescriptionKey: "Post text cannot be empty."]
            )
        }

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanAuthorUid)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(cleanPostId)
            .updateData(["text": cleanText])
    }

    func deleteMindLoomPost(authorUid: String, postId: String) async throws {
        let cleanAuthorUid = authorUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorUid.isEmpty, !cleanPostId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9022,
                userInfo: [NSLocalizedDescriptionKey: "Post reference is missing."]
            )
        }

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanAuthorUid)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(cleanPostId)
            .delete()
    }

    func fetchMindLoomComments(post: MindLoomPostRecord, limit: Int = 250) async throws -> [MindLoomCommentRecord] {
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty, !postId.isEmpty else { return [] }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)
            .collection(FirestoreSubcollection.comments.rawValue)
            .order(by: "timestamp", descending: false)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            if let decoded = try? doc.data(as: MindLoomCommentRecord.self) {
                return decoded
            }
            let data = doc.data()
            return MindLoomCommentRecord(
                id: doc.documentID,
                authorId: data["authorId"] as? String,
                authorName: data["authorName"] as? String,
                authorProfileUrl: data["authorProfileUrl"] as? String,
                text: data["text"] as? String,
                isOwnerResponse: data["isOwnerResponse"] as? Bool,
                timestamp: data["timestamp"] as? Timestamp
            )
        }
    }

    func postMindLoomComment(user: AppSessionUser, post: MindLoomPostRecord, text: String) async throws {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9023,
                userInfo: [NSLocalizedDescriptionKey: "Comment text cannot be empty."]
            )
        }

        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty, !postId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9024,
                userInfo: [NSLocalizedDescriptionKey: "Post reference is missing."]
            )
        }

        let (displayName, profileUrl) = try await fetchUserIdentity(user: user)
        let jokeRef = db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)
        let commentRef = jokeRef.collection(FirestoreSubcollection.comments.rawValue).document()

        // commentsCount is incremented by Cloud Function onCreate (clients cannot mutate it on the parent joke).
        try await commentRef.setData(
            [
                "authorId": user.uid,
                "authorName": displayName,
                "authorProfileUrl": profileUrl as Any,
                "text": cleanText,
                "timestamp": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    func createMindLoomPost(
        user: AppSessionUser,
        text: String,
        attachment: CommunityAttachmentDraft?
    ) async throws {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty || attachment != nil else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9001,
                userInfo: [NSLocalizedDescriptionKey: "Enter text or attach media before posting."]
            )
        }

        let (displayName, profileUrl) = try await fetchUserIdentity(user: user)

        var mediaType = "TEXT"
        var mediaUrl: String?

        if let attachment {
            mediaType = attachment.type.rawValue.uppercased()
            mediaUrl = try await uploadMindLoomAttachment(ownerUid: user.uid, attachment: attachment)
        }

        let postRef = db.collection(FirestoreCollection.users.rawValue)
            .document(user.uid)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document()

        try await postRef.setData(
            [
                "authorId": user.uid,
                "authorName": displayName,
                "authorProfileUrl": profileUrl as Any,
                "text": cleanText,
                "mediaUrl": mediaUrl as Any,
                "mediaType": mediaType,
                "status": "ACTIVE",
                "likes": [],
                "commentsCount": 0,
                "timestamp": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    func toggleMindLoomLike(post: MindLoomPostRecord, uid: String) async throws {
        guard let postId = post.id, !postId.isEmpty else { return }
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9002,
                userInfo: [NSLocalizedDescriptionKey: "Cannot like this post because author information is missing."]
            )
        }

        let likes = post.likes ?? []
        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)

        if likes.contains(uid) {
            try await ref.updateData(["likes": FieldValue.arrayRemove([uid])])
        } else {
            try await ref.updateData(["likes": FieldValue.arrayUnion([uid])])
        }
    }

    func fetchMindLoomProfile(authorId: String) async throws -> MindLoomProfileSummary {
        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(authorId).getDocument()
        let userData = userDoc.data() ?? [:]

        // Keep profile loading resilient when one optional subquery is blocked by rules.
        let followersSnapshot = try? await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.followers.rawValue)
            .getDocuments()

        let followingSnapshot = try? await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.following.rawValue)
            .getDocuments()

        let authorPosts = (try? await fetchMindLoomPosts(authorId: authorId, limit: 300)) ?? []

        let followers = followersSnapshot?.documents.count ?? 0
        let following = followingSnapshot?.documents.count ?? 0
        let likesCount = authorPosts.reduce(0) { $0 + (($1.likes ?? []).count) }

        return MindLoomProfileSummary(
            authorId: authorId,
            authorName: (userData["name"] as? String) ?? (userData["username"] as? String) ?? "User",
            authorEmail: (userData["email"] as? String) ?? "",
            authorProfileUrl: (userData["profileImageUrl"] as? String) ?? (userData["profilePictureUrl"] as? String),
            followersCount: followers,
            followingCount: following,
            likesCount: likesCount
        )
    }

    func setFollow(currentUid: String, targetUid: String, follow: Bool) async throws {
        guard currentUid != targetUid else { return }

        let targetFollowersRef = db.collection(FirestoreCollection.users.rawValue)
            .document(targetUid)
            .collection(FirestoreSubcollection.followers.rawValue)
            .document(currentUid)

        let currentFollowingRef = db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.following.rawValue)
            .document(targetUid)

        if follow {
            try await targetFollowersRef.setData(["uid": currentUid, "timestamp": FieldValue.serverTimestamp()], merge: true)
            try await currentFollowingRef.setData(["uid": targetUid, "timestamp": FieldValue.serverTimestamp()], merge: true)
        } else {
            try? await targetFollowersRef.delete()
            try? await currentFollowingRef.delete()
        }
    }

    func isFollowing(currentUid: String, targetUid: String) async throws -> Bool {
        let snap = try await db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.following.rawValue)
            .document(targetUid)
            .getDocument()
        return snap.exists
    }

    func fetchFollowingIds(currentUid: String, limit: Int = 500) async throws -> Set<String> {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.following.rawValue)
            .limit(to: limit)
            .getDocuments()
        return Set(snapshot.documents.map { $0.documentID })
    }

    func fetchMarketplaceItems(limit: Int = 120) async throws -> [MarketplaceItemRecord] {
        let snapshot = try await db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            let status = (data["status"] as? String)?.uppercased() ?? "AVAILABLE"
            let isDeleted = (data["isDeleted"] as? Bool) ?? false
            guard !isDeleted else { return nil }
            guard status == "AVAILABLE" || status == "ACTIVE" || status == "OPEN" else { return nil }
            return try? doc.data(as: MarketplaceItemRecord.self)
        }
    }

    func createMarketplaceItem(
        user: AppSessionUser,
        title: String,
        description: String,
        category: String,
        price: Double,
        sellerPhone: String,
        locationName: String,
        latitude: Double,
        longitude: Double,
        images: [CommunityAttachmentDraft]
    ) async throws {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanDescription.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9030,
                userInfo: [NSLocalizedDescriptionKey: "Title and description are required."]
            )
        }

        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(user.uid).getDocument()
        let userData = userDoc.data() ?? [:]
        let sellerName = (userData["name"] as? String) ?? (userData["username"] as? String) ?? (user.email ?? "Seller")
        let resolvedSellerPhone = sellerPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ((userData["phoneNumber"] as? String) ?? "")
            : sellerPhone.trimmingCharacters(in: .whitespacesAndNewlines)

        var imageUrls: [String] = []
        for image in images where image.type == .image {
            let uploaded = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: image,
                rootFolder: StorageFolder.marketplaceImages.rawValue
            )
            imageUrls.append(uploaded)
        }

        try await db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .document()
            .setData([
                "title": cleanTitle,
                "description": cleanDescription,
                "price": price,
                "category": category,
                "sellerName": sellerName,
                "sellerId": user.uid,
                "sellerPhone": resolvedSellerPhone,
                "imageUrls": imageUrls,
                "locationName": locationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Global"
                    : locationName.trimmingCharacters(in: .whitespacesAndNewlines),
                "countryCode": "INT",
                "latitude": latitude,
                "longitude": longitude,
                "status": "AVAILABLE",
                "timestamp": FieldValue.serverTimestamp()
            ])
    }

    func updateMarketplaceItem(
        user: AppSessionUser,
        itemId: String,
        title: String,
        description: String,
        category: String,
        price: Double,
        sellerPhone: String,
        locationName: String,
        latitude: Double,
        longitude: Double,
        existingImageUrls: [String],
        newImages: [CommunityAttachmentDraft]
    ) async throws {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9031,
                userInfo: [NSLocalizedDescriptionKey: "Item ID is missing."]
            )
        }

        let itemRef = db.collection(FirestoreCollection.marketplaceItems.rawValue).document(cleanItemId)
        let snap = try await itemRef.getDocument()
        guard snap.exists else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9037,
                userInfo: [NSLocalizedDescriptionKey: "Listing not found or already removed."]
            )
        }
        let data = snap.data() ?? [:]
        let sellerId = (data["sellerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sellerId.isEmpty, sellerId == user.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9038,
                userInfo: [NSLocalizedDescriptionKey: "Only the seller can edit this listing."]
            )
        }
        let isDeleted = (data["isDeleted"] as? Bool) ?? false
        if isDeleted {
            throw NSError(
                domain: "CommunityRepository",
                code: 9039,
                userInfo: [NSLocalizedDescriptionKey: "This listing was removed."]
            )
        }

        var mergedImageUrls = existingImageUrls
        for image in newImages where image.type == .image {
            let uploaded = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: image,
                rootFolder: StorageFolder.marketplaceImages.rawValue
            )
            mergedImageUrls.append(uploaded)
        }

        try await itemRef.updateData([
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "category": category.trimmingCharacters(in: .whitespacesAndNewlines),
            "price": price,
            "sellerPhone": sellerPhone.trimmingCharacters(in: .whitespacesAndNewlines),
            "locationName": locationName.trimmingCharacters(in: .whitespacesAndNewlines),
            "latitude": latitude,
            "longitude": longitude,
            "imageUrls": mergedImageUrls,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func deleteMarketplaceItem(itemId: String) async throws {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9032,
                userInfo: [NSLocalizedDescriptionKey: "Item ID is missing."]
            )
        }

        guard let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !currentUid.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9040,
                userInfo: [NSLocalizedDescriptionKey: "Please log in."]
            )
        }

        let itemRef = db.collection(FirestoreCollection.marketplaceItems.rawValue).document(cleanItemId)
        let snap = try await itemRef.getDocument()
        guard snap.exists else { return }
        let data = snap.data() ?? [:]
        let sellerId = (data["sellerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sellerId.isEmpty, sellerId == currentUid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9041,
                userInfo: [NSLocalizedDescriptionKey: "Only the seller can delete this listing."]
            )
        }

        // Soft delete so clients with cached ids can gracefully filter it out.
        try await itemRef.setData(
            [
                "isDeleted": true,
                "status": "DELETED",
                "deletedAt": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    func submitMarketplacePurchaseRequest(buyerUid: String, item: MarketplaceItemRecord) async throws {
        let cleanBuyer = buyerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let itemId = (item.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let price = item.price ?? 0
        guard !cleanBuyer.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9033,
                userInfo: [NSLocalizedDescriptionKey: "Please log in."]
            )
        }
        guard !itemId.isEmpty, !sellerId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9034,
                userInfo: [NSLocalizedDescriptionKey: "Seller info missing."]
            )
        }
        guard cleanBuyer != sellerId else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9035,
                userInfo: [NSLocalizedDescriptionKey: "You cannot buy your own item."]
            )
        }

        let itemRef = db.collection(FirestoreCollection.marketplaceItems.rawValue).document(itemId)
        let purchaseRef = db.collection(FirestoreCollection.purchaseRequests.rawValue).document()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction({ transaction, errorPointer in
                do {
                    let itemSnap = try transaction.getDocument(itemRef)
                    guard itemSnap.exists else {
                        throw NSError(
                            domain: "CommunityRepository",
                            code: 9042,
                            userInfo: [NSLocalizedDescriptionKey: "Listing not found."]
                        )
                    }

                    let data = itemSnap.data() ?? [:]
                    let isDeleted = (data["isDeleted"] as? Bool) ?? false
                    if isDeleted {
                        throw NSError(
                            domain: "CommunityRepository",
                            code: 9043,
                            userInfo: [NSLocalizedDescriptionKey: "This listing was removed."]
                        )
                    }

                    let liveSellerId = (data["sellerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if liveSellerId.isEmpty || liveSellerId == cleanBuyer {
                        throw NSError(
                            domain: "CommunityRepository",
                            code: 9044,
                            userInfo: [NSLocalizedDescriptionKey: "You cannot buy this item."]
                        )
                    }

                    let status = (data["status"] as? String)?.uppercased() ?? "AVAILABLE"
                    guard status == "AVAILABLE" || status == "ACTIVE" || status == "OPEN" else {
                        throw NSError(
                            domain: "CommunityRepository",
                            code: 9045,
                            userInfo: [NSLocalizedDescriptionKey: "This item is not available right now."]
                        )
                    }

                    // Reserve item to avoid multi-buyer races.
                    transaction.updateData(
                        [
                            "status": "RESERVED",
                            "reservedBy": cleanBuyer,
                            "reservedAt": FieldValue.serverTimestamp()
                        ],
                        forDocument: itemRef
                    )

                    transaction.setData(
                        [
                            "buyerId": cleanBuyer,
                            "sellerId": liveSellerId,
                            "itemId": itemId,
                            "price": price,
                            "status": "pending",
                            "createdAt": FieldValue.serverTimestamp()
                        ],
                        forDocument: purchaseRef,
                        merge: true
                    )

                    return nil
                } catch let err as NSError {
                    errorPointer?.pointee = err
                    return nil
                }
            }, completion: { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    func sendMarketplaceChatInvitation(
        sender: AppSessionUser,
        item: MarketplaceItemRecord
    ) async throws -> String {
        let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sellerId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9036,
                userInfo: [NSLocalizedDescriptionKey: "Seller info missing."]
            )
        }

        return try await sendSponsoredChatInvitation(
            sender: sender,
            recipientId: sellerId,
            contextLabel: "Marketplace: \(item.title ?? "Listing")",
            duplicateMessage: "Invitation already sent to \(item.sellerName ?? "seller")."
        )
    }

    func fetchAdvertisements(limit: Int = 120) async throws -> [AdvertisementRecord] {
        let snapshot = try await db.collection(FirestoreCollection.advertisements.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard isActiveCommunityDoc(data) else { return nil }
            return try? doc.data(as: AdvertisementRecord.self)
        }
    }

    func createAdvertisement(
        user: AppSessionUser,
        title: String,
        description: String,
        targetUrl: String,
        ownerPhone: String,
        media: [CommunityAttachmentDraft]
    ) async throws {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTargetUrl = targetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOwnerPhone = ownerPhone.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanTitle.isEmpty, !cleanDescription.isEmpty, !cleanTargetUrl.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9003,
                userInfo: [NSLocalizedDescriptionKey: "Title, description, and target URL are required."]
            )
        }
        guard !media.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9004,
                userInfo: [NSLocalizedDescriptionKey: "Add media before publishing an ad."]
            )
        }

        let (displayName, _) = try await fetchUserIdentity(user: user)
        let sponsorName = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Volunteer App Partner"
            : displayName
        var imageUrls: [String] = []
        var mediaPayload: [[String: String]] = []
        for item in media {
            let uploadedUrl = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: item,
                rootFolder: StorageFolder.ads.rawValue
            )
            mediaPayload.append([
                "url": uploadedUrl,
                "type": item.type.storageType,
                "name": item.fileName
            ])
            if item.type == .image {
                imageUrls.append(uploadedUrl)
            }
        }

        let payload: [String: Any] = [
            "title": cleanTitle,
            "description": cleanDescription,
            "targetUrl": cleanTargetUrl,
            "ownerPhone": cleanOwnerPhone,
            "mediaUrls": imageUrls,
            "media": mediaPayload,
            "sponsor": sponsorName,
            "ownerId": user.uid
        ]

        try await postSponsoredAd(payload: payload)
    }

    func updateAdvertisement(
        user: AppSessionUser,
        adId: String,
        title: String,
        description: String,
        targetUrl: String,
        ownerPhone: String,
        newMedia: [CommunityAttachmentDraft]
    ) async throws {
        let cleanAdId = adId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAdId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9010,
                userInfo: [NSLocalizedDescriptionKey: "Advertisement ID is missing."]
            )
        }
        let adRef = db.collection(FirestoreCollection.advertisements.rawValue).document(cleanAdId)
        let snap = try await adRef.getDocument()
        guard snap.exists else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9046,
                userInfo: [NSLocalizedDescriptionKey: "Advertisement not found or already removed."]
            )
        }
        let data = snap.data() ?? [:]
        let ownerId = (data["ownerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ownerId.isEmpty, ownerId == user.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9047,
                userInfo: [NSLocalizedDescriptionKey: "Only the advertiser can edit this ad."]
            )
        }
        if (data["isDeleted"] as? Bool) == true {
            throw NSError(
                domain: "CommunityRepository",
                code: 9048,
                userInfo: [NSLocalizedDescriptionKey: "This ad was removed."]
            )
        }

        var updates: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "targetUrl": targetUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            "ownerPhone": ownerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        ]

        if !newMedia.isEmpty {
            var imageUrls: [String] = []
            var mediaPayload: [[String: String]] = []
            for item in newMedia {
                let uploadedUrl = try await uploadGenericAttachment(
                    ownerUid: user.uid,
                    attachment: item,
                    rootFolder: StorageFolder.ads.rawValue
                )
                mediaPayload.append([
                    "url": uploadedUrl,
                    "type": item.type.storageType,
                    "name": item.fileName
                ])
                if item.type == .image {
                    imageUrls.append(uploadedUrl)
                }
            }
            updates["mediaUrls"] = imageUrls
            updates["media"] = mediaPayload
        }

        updates["updatedAt"] = FieldValue.serverTimestamp()
        try await adRef.updateData(updates)
    }

    func deleteAdvertisement(adId: String) async throws {
        let cleanAdId = adId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAdId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9011,
                userInfo: [NSLocalizedDescriptionKey: "Advertisement ID is missing."]
            )
        }

        guard let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !currentUid.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9049,
                userInfo: [NSLocalizedDescriptionKey: "You must be logged in."]
            )
        }

        let adRef = db.collection(FirestoreCollection.advertisements.rawValue).document(cleanAdId)
        let snap = try await adRef.getDocument()
        guard snap.exists else { return }
        let data = snap.data() ?? [:]
        let ownerId = (data["ownerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ownerId.isEmpty, ownerId == currentUid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9050,
                userInfo: [NSLocalizedDescriptionKey: "Only the advertiser can delete this ad."]
            )
        }

        // Soft delete for safety and consistent feed filtering.
        try await adRef.setData(
            [
                "isDeleted": true,
                "status": "DELETED",
                "deletedAt": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    func fetchGarageSales(limit: Int = 120) async throws -> [GarageSaleRecord] {
        let snapshot = try await db.collection(FirestoreCollection.garageSales.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard isActiveCommunityDoc(data) else { return nil }
            return try? doc.data(as: GarageSaleRecord.self)
        }
    }

    func createGarageSale(
        user: AppSessionUser,
        title: String,
        description: String,
        contactName: String,
        contactPhone: String,
        contactEmail: String,
        address: String,
        city: String,
        state: String,
        postalCode: String,
        latitude: Double?,
        longitude: Double?,
        media: [CommunityAttachmentDraft]
    ) async throws {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContactName = contactName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanTitle.isEmpty, !cleanDescription.isEmpty, !cleanContactName.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9005,
                userInfo: [NSLocalizedDescriptionKey: "Title, description, and contact name are required."]
            )
        }

        var mediaPayload: [[String: String]] = []
        for item in media {
            let uploadedUrl = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: item,
                rootFolder: StorageFolder.garageSales.rawValue
            )
            mediaPayload.append([
                "url": uploadedUrl,
                "type": item.type.storageType,
                "name": item.fileName
            ])
        }

        try await db.collection(FirestoreCollection.garageSales.rawValue)
            .document()
            .setData([
                "title": cleanTitle,
                "description": cleanDescription,
                "contactName": cleanContactName,
                "contactPhone": contactPhone.trimmingCharacters(in: .whitespacesAndNewlines),
                "contactEmail": contactEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                "address": address.trimmingCharacters(in: .whitespacesAndNewlines),
                "city": city.trimmingCharacters(in: .whitespacesAndNewlines),
                "state": state.trimmingCharacters(in: .whitespacesAndNewlines),
                "postalCode": postalCode.trimmingCharacters(in: .whitespacesAndNewlines),
                "latitude": latitude as Any,
                "longitude": longitude as Any,
                "media": mediaPayload,
                "ownerId": user.uid,
                "timestamp": FieldValue.serverTimestamp()
            ])
    }

    func submitGarageSalePayment(
        buyerUid: String,
        sellerUid: String,
        garageSaleId: String,
        amount: Double
    ) async throws {
        let cleanBuyerUid = buyerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSellerUid = sellerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanGarageSaleId = garageSaleId.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanBuyerUid.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9012,
                userInfo: [NSLocalizedDescriptionKey: "You must be logged in."]
            )
        }
        guard !cleanSellerUid.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9013,
                userInfo: [NSLocalizedDescriptionKey: "Seller information is missing."]
            )
        }
        guard cleanBuyerUid != cleanSellerUid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9051,
                userInfo: [NSLocalizedDescriptionKey: "You cannot pay yourself."]
            )
        }
        guard !cleanGarageSaleId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9014,
                userInfo: [NSLocalizedDescriptionKey: "Garage sale ID is missing."]
            )
        }
        guard amount > 0 else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9015,
                userInfo: [NSLocalizedDescriptionKey: "Enter a valid amount."]
            )
        }

        // Validate the sale exists and is owned by the expected seller before recording a payment request.
        let saleRef = db.collection(FirestoreCollection.garageSales.rawValue).document(cleanGarageSaleId)
        let saleSnap = try await saleRef.getDocument()
        guard saleSnap.exists else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9052,
                userInfo: [NSLocalizedDescriptionKey: "Garage sale not found."]
            )
        }
        let saleData = saleSnap.data() ?? [:]
        let ownerId = (saleData["ownerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ownerId.isEmpty, ownerId == cleanSellerUid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9053,
                userInfo: [NSLocalizedDescriptionKey: "Seller mismatch for this garage sale."]
            )
        }
        if (saleData["isDeleted"] as? Bool) == true {
            throw NSError(
                domain: "CommunityRepository",
                code: 9054,
                userInfo: [NSLocalizedDescriptionKey: "This garage sale is no longer available."]
            )
        }

        try await db.collection(FirestoreCollection.garageSalePayments.rawValue)
            .document()
            .setData([
                "buyerId": cleanBuyerUid,
                "sellerId": cleanSellerUid,
                "garageSaleId": cleanGarageSaleId,
                "amount": amount,
                "status": "pending",
                "timestamp": FieldValue.serverTimestamp()
            ])
    }

    func sendSponsoredChatInvitation(
        sender: AppSessionUser,
        recipientId: String,
        contextLabel: String,
        duplicateMessage: String
    ) async throws -> String {
        let cleanRecipientId = recipientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRecipientId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9016,
                userInfo: [NSLocalizedDescriptionKey: "Recipient information is missing."]
            )
        }

        let invitationRef = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanRecipientId)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .document(sender.uid)

        let existing = try await invitationRef.getDocument()
        if existing.exists {
            return duplicateMessage
        }

        let (senderName, senderProfileImageUrl) = try await fetchUserIdentity(user: sender)

        try await invitationRef.setData(
            [
                "senderId": sender.uid,
                "senderName": senderName,
                "senderProfilePicUrl": senderProfileImageUrl ?? "",
                "senderProfileImageUrl": senderProfileImageUrl ?? "",
                "status": "pending",
                "timestamp": FieldValue.serverTimestamp(),
                "context": contextLabel
            ],
            merge: true
        )

        return "Chat invitation sent!"
    }

    private func postSponsoredAd(payload: [String: Any]) async throws {
        let response = try await FunctionsService.shared.callMap(function: .postSponsoredAd, data: payload)
        if let success = response["success"] as? Bool, !success {
            let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeMessage: String
            if let message, !message.isEmpty {
                safeMessage = message
            } else {
                safeMessage = "Failed to post sponsored ad."
            }
            throw NSError(
                domain: "CommunityRepository",
                code: 9028,
                userInfo: [NSLocalizedDescriptionKey: safeMessage]
            )
        }
    }

    private func fetchUserIdentity(user: AppSessionUser) async throws -> (String, String?) {
        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(user.uid).getDocument()
        let data = userDoc.data() ?? [:]
        let displayName = (data["name"] as? String)
            ?? (data["username"] as? String)
            ?? (user.email ?? "User")
        let profileUrl = (data["profileImageUrl"] as? String) ?? (data["profilePictureUrl"] as? String)
        return (displayName, profileUrl)
    }

    private func uploadMindLoomAttachment(ownerUid: String, attachment: CommunityAttachmentDraft) async throws -> String {
        let folder: String
        switch attachment.type {
        case .image:
            folder = StorageFolder.jokeImages.rawValue
        case .video:
            folder = StorageFolder.jokeVideos.rawValue
        case .document:
            folder = StorageFolder.jokeDocs.rawValue
        }
        return try await uploadGenericAttachment(ownerUid: ownerUid, attachment: attachment, rootFolder: folder)
    }

    private func uploadGenericAttachment(
        ownerUid: String,
        attachment: CommunityAttachmentDraft,
        rootFolder: String
    ) async throws -> String {
        let suffix = normalizedExtension(from: attachment.fileName, fallbackType: attachment.type)
        let filePath = "\(rootFolder)/\(ownerUid)/\(UUID().uuidString)\(suffix)"
        let ref = storage.reference().child(filePath)

        let metadata = StorageMetadata()
        metadata.contentType = attachment.contentType

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ref.putData(attachment.data, metadata: metadata) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        let url: URL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            ref.downloadURL { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(
                        throwing: NSError(
                            domain: "CommunityRepository",
                            code: 9009,
                            userInfo: [NSLocalizedDescriptionKey: "Upload completed, but download URL was unavailable."]
                        )
                    )
                }
            }
        }

        return url.absoluteString
    }

    private func normalizedExtension(from fileName: String, fallbackType: CommunityAttachmentType) -> String {
        let ext = (fileName as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ext.isEmpty {
            return ".\(ext.lowercased())"
        }

        switch fallbackType {
        case .image:
            return ".jpg"
        case .video:
            return ".mp4"
        case .document:
            return ".pdf"
        }
    }

    private func isActiveCommunityDoc(_ data: [String: Any]) -> Bool {
        if (data["isDeleted"] as? Bool) == true { return false }
        let status = (data["status"] as? String)?.uppercased() ?? "ACTIVE"
        if ["DELETED", "REMOVED", "INACTIVE", "REJECTED", "HIDDEN", "ARCHIVED", "CLOSED", "DISABLED"].contains(status) {
            return false
        }
        return true
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        let text = nsError.localizedDescription.lowercased()
        return text.contains("permission_denied")
            || text.contains("insufficient permissions")
            || text.contains("missing or insufficient permissions")
    }

    private func dedupeMindLoomPosts(_ posts: [MindLoomPostRecord]) -> [MindLoomPostRecord] {
        var seen = Set<String>()
        var output: [MindLoomPostRecord] = []
        output.reserveCapacity(posts.count)

        for post in posts {
            let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(authorId)#\(postId)"
            if seen.contains(key) { continue }
            seen.insert(key)
            output.append(post)
        }
        return output
    }
}
