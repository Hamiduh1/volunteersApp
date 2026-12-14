@file:OptIn(ExperimentalMaterial3Api::class)

package com.example.volunteersApp.ui.gallery

import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AddPhotoAlternate
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.SubcomposeAsyncImage
import com.example.volunteersApp.models.ImgUpload

@Composable
fun GalleryScreen(viewModel: GalleryViewModel, onBack: () -> Unit) {
    val uiState by viewModel.uiState.collectAsState()
    val context = LocalContext.current
    var eventName by remember { mutableStateOf("") }
    var search by remember { mutableStateOf("") }
    var showUpload by remember { mutableStateOf(false) }
    var selectedPhoto by remember { mutableStateOf<ImgUpload?>(null) }
    val images = remember(uiState.images, search) {
        val query = search.trim()
        if (query.isEmpty()) uiState.images else uiState.images.filter { it.name.contains(query, ignoreCase = true) }
    }
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null && eventName.isNotBlank()) {
            viewModel.uploadImage(uri, eventName.trim())
            showUpload = false
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Gallery", fontWeight = FontWeight.Bold) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = { showUpload = true }, enabled = !uiState.isLoading) {
                        Icon(Icons.Default.AddPhotoAlternate, contentDescription = "Upload a photo")
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            OutlinedTextField(
                value = search,
                onValueChange = { search = it },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                placeholder = { Text("Search event photos") },
                leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                trailingIcon = if (search.isNotEmpty()) {
                    { IconButton(onClick = { search = "" }) { Icon(Icons.Default.Close, "Clear search") } }
                } else null,
                singleLine = true,
                shape = RoundedCornerShape(14.dp),
            )
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Event photos", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                Text("${images.size} photos", style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (uiState.isLoading) LinearProgressIndicator(Modifier.fillMaxWidth())
            uiState.error?.takeIf { it.isNotBlank() }?.let {
                Text(it, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                    color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }
            if (images.isEmpty()) {
                Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(Icons.Default.PhotoLibrary, contentDescription = null,
                            modifier = Modifier.size(40.dp), tint = MaterialTheme.colorScheme.primary)
                        Spacer(Modifier.height(12.dp))
                        Text(if (search.isBlank()) "No photos yet" else "No matching photos",
                            style = MaterialTheme.typography.titleMedium)
                        Text(if (search.isBlank()) "Upload an event photo to get started." else "Try another event name.",
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 150.dp),
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 12.dp, end = 12.dp, bottom = 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(images, key = { it.id }) { image ->
                        GalleryItemCard(image, onClick = { selectedPhoto = image })
                    }
                }
            }
        }
    }

    if (showUpload) {
        ModalBottomSheet(onDismissRequest = { showUpload = false }) {
            Column(Modifier.fillMaxWidth().imePadding().padding(horizontal = 24.dp).padding(bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text("Share an event photo", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text("Add the event name so others can find it.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                OutlinedTextField(value = eventName, onValueChange = { eventName = it },
                    label = { Text("Event name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Button(onClick = {
                    if (eventName.isBlank()) Toast.makeText(context, "Enter an event name to continue", Toast.LENGTH_SHORT).show()
                    else imagePicker.launch("image/*")
                }, modifier = Modifier.fillMaxWidth(), enabled = !uiState.isLoading) {
                    Icon(Icons.Default.AddPhotoAlternate, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text("Choose photo")
                }
            }
        }
    }

    selectedPhoto?.let { photo ->
        Dialog(onDismissRequest = { selectedPhoto = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Box(Modifier.fillMaxSize().background(Color.Black)) {
                GalleryImage(photo, Modifier.fillMaxSize(), ContentScale.Fit)
                Row(Modifier.fillMaxWidth().align(Alignment.TopStart).statusBarsPadding()
                    .background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { selectedPhoto = null }) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Close photo", tint = Color.White)
                    }
                    Text(photo.name, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }
}

@Composable
fun GalleryItemCard(image: ImgUpload, onClick: () -> Unit = {}) {
    Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(12.dp))
        .background(MaterialTheme.colorScheme.surfaceVariant).clickable(onClick = onClick)) {
        GalleryImage(image, Modifier.fillMaxSize(), ContentScale.Crop)
        Text(
            image.name,
            modifier = Modifier.align(Alignment.BottomStart).fillMaxWidth()
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.75f))))
                .padding(start = 10.dp, end = 10.dp, top = 24.dp, bottom = 9.dp),
            color = Color.White,
            style = MaterialTheme.typography.labelLarge,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun GalleryImage(image: ImgUpload, modifier: Modifier, scale: ContentScale) {
    SubcomposeAsyncImage(
        model = image.imageUrl,
        contentDescription = "Photo from ${image.name}",
        modifier = modifier,
        contentScale = scale,
        loading = { Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() } },
        error = { Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text("Photo unavailable", color = if (scale == ContentScale.Fit) Color.White else MaterialTheme.colorScheme.onSurfaceVariant)
        } },
    )
}
