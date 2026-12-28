package com.example.volunteersApp.ui.gallery

import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.example.volunteersApp.firebase.FirestoreCollection
import com.example.volunteersApp.firebase.StorageFolder
import com.example.volunteersApp.models.ImgUpload
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.firestore
import com.google.firebase.storage.storage
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.util.UUID

internal const val GALLERY_MAX_PHOTOS_PER_POST = 10
internal const val GALLERY_EVENT_NAME_MAX_LENGTH = 80

data class GalleryUiState(
    val images: List<ImgUpload> = emptyList(),
    val isLoading: Boolean = false,
    val uploadProgress: Float = 0f,
    val error: String? = null
)

data class GalleryPostGroup(
    val key: String,
    val name: String,
    val photos: List<ImgUpload>,
)

internal fun galleryPostKey(image: ImgUpload): String {
    val postId = image.eventId?.trim().orEmpty()
    if (postId.isNotEmpty()) return "post:$postId"
    val uploader = image.uploaderId?.trim().orEmpty().ifBlank { "unknown" }
    val name = image.name.trim().lowercase()
    return "legacy:$uploader|$name"
}

internal fun groupGalleryPosts(images: List<ImgUpload>): List<GalleryPostGroup> {
    val grouped = linkedMapOf<String, MutableList<ImgUpload>>()
    images.forEach { image ->
        grouped.getOrPut(galleryPostKey(image)) { mutableListOf() }.add(image)
    }
    return grouped.map { (key, photos) ->
        GalleryPostGroup(
            key = key,
            name = photos.first().name.ifBlank { "Untitled" },
            photos = photos,
        )
    }
}

class GalleryViewModel : ViewModel() {
    private val db = Firebase.firestore
    private val storage = Firebase.storage
    private val auth = Firebase.auth
    private val _uiState = MutableStateFlow(GalleryUiState())
    val uiState = _uiState.asStateFlow()
    private var imagesListener: ListenerRegistration? = null

    init {
        listenForImages()
    }

    private fun listenForImages() {
        imagesListener?.remove()
        imagesListener = db.collection(FirestoreCollection.GALLERY_UPLOADS)
            .orderBy("timestamp", Query.Direction.DESCENDING)
            .addSnapshotListener { snapshot, e ->
                if (e != null) {
                    _uiState.update { it.copy(error = e.localizedMessage) }
                    return@addSnapshotListener
                }
                val images = snapshot?.toObjects(ImgUpload::class.java) ?: emptyList()
                _uiState.update { it.copy(images = images, error = null) }
            }
    }

    fun uploadImages(uris: List<Uri>, eventName: String) {
        val photos = uris.distinct().take(GALLERY_MAX_PHOTOS_PER_POST)
        val cleanName = eventName.trim().take(GALLERY_EVENT_NAME_MAX_LENGTH)
        if (photos.isEmpty() || cleanName.isEmpty()) return

        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, uploadProgress = 0f, error = null) }
            var uploaded = 0
            try {
                val currentUser = auth.currentUser
                    ?: throw IllegalStateException("You must be logged in to upload gallery images.")
                val postId = UUID.randomUUID().toString()
                val uploaderName = currentUser.displayName?.trim()?.take(GALLERY_EVENT_NAME_MAX_LENGTH)
                    ?.takeIf { it.isNotEmpty() }

                photos.forEachIndexed { index, uri ->
                    val safeName = cleanName.replace(" ", "_").replace("/", "_")
                    val fileName = "${safeName}_${System.currentTimeMillis()}_$index.jpg"
                    val storagePath = StorageFolder.galleryUpload(currentUser.uid, fileName)
                    val ref = storage.reference.child(storagePath)
                    ref.putFile(uri).await()
                    val downloadUrl = ref.downloadUrl.await().toString()
                    val newUpload = ImgUpload(
                        name = cleanName,
                        imageUrl = downloadUrl,
                        imagePathInStorage = storagePath,
                        uploaderId = currentUser.uid,
                        eventId = postId,
                    )
                    val payload = hashMapOf<String, Any>(
                        "name" to newUpload.name,
                        "imageUrl" to newUpload.imageUrl,
                        "imagePathInStorage" to newUpload.imagePathInStorage.orEmpty(),
                        "uploaderId" to currentUser.uid,
                        "eventId" to postId,
                        "timestamp" to com.google.firebase.firestore.FieldValue.serverTimestamp(),
                    )
                    if (uploaderName != null) payload["uploaderName"] = uploaderName
                    db.collection(FirestoreCollection.GALLERY_UPLOADS).add(payload).await()
                    uploaded += 1
                    _uiState.update {
                        it.copy(uploadProgress = uploaded.toFloat() / photos.size.toFloat())
                    }
                }

                _uiState.update { it.copy(isLoading = false, uploadProgress = 0f) }
            } catch (e: Exception) {
                val message = if (uploaded > 0) {
                    "Uploaded $uploaded of ${photos.size} photos. ${e.localizedMessage.orEmpty()}".trim()
                } else {
                    e.localizedMessage
                }
                _uiState.update { it.copy(isLoading = false, uploadProgress = 0f, error = message) }
            }
        }
    }

    override fun onCleared() {
        imagesListener?.remove()
        imagesListener = null
        super.onCleared()
    }
}
