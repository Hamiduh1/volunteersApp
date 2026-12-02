package com.example.volunteersApp.wallet

import android.util.Log
import com.example.volunteersApp.firebase.FirestoreCollection
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import java.util.Locale

/** Read-only recovery for collections created before their activity row exists. */
internal class PendingTransferCollectionsListener(
    private val db: FirebaseFirestore,
    private val onUpdate: (List<Transaction>) -> Unit,
) {
    private var listener: ListenerRegistration? = null

    fun start(uid: String) {
        remove()
        listener = db.collection(FirestoreCollection.PAYOUT_REQUESTS)
            .whereEqualTo("senderId", uid)
            .whereIn("status", listOf(
                "PENDING", "PENDING_PROVIDER", "PROCESSING", "PROCESSING_PROVIDER",
                "FUNDING_RECONCILIATION_REQUIRED", "COLLECTION_SUBMISSION_RECONCILIATION_REQUIRED",
            ))
            .limit(100)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.w("PendingTransfers", "Pending transfer recovery unavailable", error)
                    return@addSnapshotListener
                }
                onUpdate(snapshot?.documents.orEmpty().mapNotNull { doc ->
                    val intent = doc.get("transferIntent") as? Map<*, *> ?: return@mapNotNull null
                    val mode = (intent["mode"] as? String)?.uppercase(Locale.US)
                    if (doc.getString("type") != "CASH_IN" ||
                        doc.getString("fundingSource") != "EXTERNAL_MOBILE_MONEY" ||
                        mode !in setOf("MM_TO_MM", "APP_USER_MOBILE_MONEY")) return@mapNotNull null
                    val recipient = intent["recipientInfo"] as? Map<*, *>
                    val name = (intent["recipientName"] as? String) ?: (recipient?.get("name") as? String)
                    val amount = (intent["requestedAmount"] as? Number)?.toDouble()
                        ?: (doc.get("requestedAmount") as? Number)?.toDouble()
                        ?: (doc.get("amount") as? Number)?.toDouble() ?: 0.0
                    Transaction(
                        id = "pending_collection_${doc.id}",
                        title = if (mode == "APP_USER_MOBILE_MONEY") "App User Transfer" else "Mobile Money Transfer",
                        amount = -kotlin.math.abs(amount),
                        type = "DEBIT",
                        status = doc.getString("status") ?: "PENDING_PROVIDER",
                        timestamp = doc.getTimestamp("createdAt")?.toDate(),
                        source = "EXTERNAL_MOBILE_MONEY",
                        payoutRequestId = doc.id,
                        collectionRequestId = doc.id,
                        sendLane = if (mode == "APP_USER_MOBILE_MONEY") "APP_USER" else "MOBILE_MONEY",
                        recipientUserId = intent["recipientUserId"] as? String,
                        recipientName = name,
                        recipientCountry = (intent["recipientCountry"] as? String) ?: (recipient?.get("country") as? String),
                        recipientPhone = intent["recipientPhone"] as? String,
                        recipientNetwork = intent["recipientNetwork"] as? String,
                        currency = "USD",
                    )
                })
            }
    }

    fun remove() {
        listener?.remove()
        listener = null
    }
}
