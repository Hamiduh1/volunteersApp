package com.example.volunteersApp.advertisement

import android.Manifest
import android.annotation.SuppressLint
import android.app.DatePickerDialog
import android.content.pm.PackageManager
import android.location.Geocoder
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import coil.compose.AsyncImage
import com.example.volunteersApp.wallet.PlatformFeeKind
import com.example.volunteersApp.wallet.PlatformFeePaymentChoice
import com.example.volunteersApp.wallet.PlatformFeePaymentSelector
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import java.util.Calendar
import java.util.Locale

private const val BULLETIN_PHOTO_LIMIT = 4

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PostBulletinAdScreen(
    existingAd: Advertisement? = null,
    viewModel: AdvertisementViewModel,
    publicFees: PublicFeeSettings?,
    feeSettingsUnavailable: Boolean,
    onNavigateUp: () -> Unit,
) {
    val context = LocalContext.current
    val isEditing = existingAd != null
    val firstStep = if (isEditing) 1 else 0
    val stepCount = if (isEditing) 3 else 4
    var step by rememberSaveable(existingAd?.id) { mutableIntStateOf(firstStep) }
    var type by rememberSaveable(existingAd?.id) {
        mutableStateOf(existingAd?.bulletinType?.raw ?: "")
    }
    var documentState by rememberSaveable(existingAd?.id) {
        mutableStateOf(existingAd?.bulletinDocumentState?.raw ?: "")
    }
    var title by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.title.orEmpty()) }
    var details by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.description.orEmpty()) }
    var locationName by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.locationName.orEmpty()) }
    var includeDate by rememberSaveable(existingAd?.id) {
        mutableStateOf(existingAd == null || existingAd.happenedAt != null)
    }
    var happenedAtMs by rememberSaveable(existingAd?.id) {
        mutableLongStateOf(existingAd?.happenedAt?.toDate()?.time ?: System.currentTimeMillis())
    }
    var timeNote by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.timeNote.orEmpty()) }
    var targetUrl by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.targetUrl.orEmpty()) }
    var phone by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.ownerPhone.orEmpty()) }
    var durationDays by rememberSaveable(existingAd?.id) { mutableIntStateOf(existingAd?.durationDays?.takeIf { it == 7 || it == 30 } ?: 30) }
    var contactChat by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.bulletinContactMethods?.contains(BulletinContactMethod.CHAT) ?: true) }
    var contactCall by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.bulletinContactMethods?.contains(BulletinContactMethod.CALL) == true) }
    var contactWhatsApp by rememberSaveable(existingAd?.id) { mutableStateOf(existingAd?.bulletinContactMethods?.contains(BulletinContactMethod.WHATSAPP) == true) }
    var selectedMedia by remember { mutableStateOf<List<GarageMediaUpload>>(emptyList()) }
    var retainedMedia by remember(existingAd?.id) {
        mutableStateOf(existingAd?.bulletinPhotos().orEmpty())
    }
    var stepError by remember { mutableStateOf<String?>(null) }
    var locating by remember { mutableStateOf(false) }
    var adPayment by remember { mutableStateOf(PlatformFeePaymentChoice.Stripe) }
    val isProcessing by viewModel.isProcessing.collectAsState()
    val selectedType = BulletinAdType.entries.firstOrNull { it.raw == type } ?: BulletinAdType.LOST
    val selectedDocument = BulletinDocumentState.entries.firstOrNull { it.raw == documentState }
    val isFoundDocument = selectedType == BulletinAdType.DOCUMENT && selectedDocument == BulletinDocumentState.FOUND
    val photoCount = retainedMedia.size + selectedMedia.size
    val adFeeDue = !isEditing && selectedType == BulletinAdType.AD && (publicFees?.adListingFeeUsd ?: 0.0) > 0.0

    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { uris ->
        val uploads = uris.map { GarageMediaUpload(it, "image", "Photo") }
        selectedMedia = (selectedMedia + uploads).distinctBy { it.uri }.take((BULLETIN_PHOTO_LIMIT - retainedMedia.size).coerceAtLeast(0))
    }

    fun fillPlace(lat: Double, lng: Double) {
        locating = true
        runCatching {
            val geocoder = Geocoder(context, Locale.getDefault())
            @Suppress("DEPRECATION")
            val address = geocoder.getFromLocation(lat, lng, 1)?.firstOrNull()
            val line = listOfNotNull(address?.featureName, address?.thoroughfare, address?.locality, address?.adminArea)
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .distinct()
                .joinToString(", ")
            if (line.isNotBlank()) locationName = line.take(200)
            else Toast.makeText(context, "Couldn't name this place. Type a nearby landmark.", Toast.LENGTH_SHORT).show()
        }.onFailure {
            Toast.makeText(context, "Couldn't name this place. Type a nearby landmark.", Toast.LENGTH_SHORT).show()
        }
        locating = false
    }

    val locationClient = remember { LocationServices.getFusedLocationProviderClient(context) }
    @SuppressLint("MissingPermission")
    fun requestPlace() {
        locating = true
        locationClient.getCurrentLocation(Priority.PRIORITY_BALANCED_POWER_ACCURACY, CancellationTokenSource().token)
            .addOnSuccessListener { location ->
                if (location != null) fillPlace(location.latitude, location.longitude)
                else {
                    locating = false
                    Toast.makeText(context, "Couldn't get your location right now.", Toast.LENGTH_SHORT).show()
                }
            }
            .addOnFailureListener {
                locating = false
                Toast.makeText(context, "Couldn't get your location right now.", Toast.LENGTH_SHORT).show()
            }
    }
    val locationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
        if (grants.values.any { it }) requestPlace()
        else Toast.makeText(context, "Location is off. Type the place instead.", Toast.LENGTH_SHORT).show()
    }

    fun contactMethods(): List<String> {
        if (isFoundDocument) return listOf("CHAT")
        return buildList {
            if (contactChat) add("CHAT")
            if (contactCall) add("CALL")
            if (contactWhatsApp) add("WHATSAPP")
        }
    }

    fun validateStep(current: Int): String? {
        val logical = if (isEditing) current + 1 else current
        return when (logical) {
            0 -> when {
                type.isBlank() -> "Choose Lost, Found, Notice, Document or Ad."
                selectedType == BulletinAdType.DOCUMENT && selectedDocument == null -> "Say whether the document was lost or found."
                else -> null
            }
            1 -> when {
                title.trim().isEmpty() || details.trim().isEmpty() -> "Add a title and a description."
                locationName.trim().isEmpty() && (existingAd?.isBulletinAd != false) -> "Add where it happened."
                locationName.trim().length > 200 -> "Keep the place under 200 characters."
                timeNote.trim().length > 60 -> "Keep the time note under 60 characters."
                targetUrl.isNotBlank() && !normalizeTargetUrl(targetUrl).startsWith("https://", true) -> "Links must start with https://."
                else -> sponsoredListingValidationError(title, details)
            }
            2 -> when {
                contactMethods().isEmpty() -> "Pick at least one way to be reached."
                contactMethods().any { it != "CHAT" } && phone.filter { it.isDigit() }.length !in 7..15 ->
                    "Add a valid phone number for calls or WhatsApp."
                else -> null
            }
            else -> null
        }
    }

    fun publish() {
        val fields = BulletinPostFields(
            adType = selectedType.raw,
            documentState = selectedDocument?.raw,
            locationName = locationName.trim().ifBlank { existingAd?.locationName.orEmpty() },
            happenedAtMillis = if (selectedType.usesDate && includeDate) happenedAtMs else null,
            timeNote = timeNote.trim(),
            contactMethods = contactMethods().ifEmpty { listOf("CHAT") },
            durationDays = durationDays,
        )
        val media = if (isFoundDocument) emptyList() else selectedMedia
        if (existingAd == null) {
            viewModel.postNewAdvertisement(
                title = title,
                description = details,
                targetUrl = targetUrl,
                ownerPhone = phone,
                mediaUploads = media,
                payment = if (adFeeDue) adPayment else PlatformFeePaymentChoice.Stripe,
                bulletin = fields,
            )
        } else {
            viewModel.updateAdvertisement(
                adId = existingAd.id,
                title = title,
                description = details,
                targetUrl = targetUrl,
                ownerPhone = phone,
                retainedExistingMedia = if (isFoundDocument) emptyList() else retainedMedia,
                newMediaUploads = media,
                bulletin = if (existingAd.isBulletinAd || locationName.isNotBlank()) fields else null,
            )
        }
    }

    Scaffold(
        containerColor = SponsoredA11yPalette.formBackground,
        topBar = {
            Column {
                TopAppBar(
                    title = {
                        Column {
                            Text(if (isEditing) "Edit ad" else "Post an ad", fontWeight = FontWeight.Bold)
                            Text(
                                "Step ${step - firstStep + 1} of $stepCount",
                                style = MaterialTheme.typography.labelMedium,
                                color = SponsoredA11yPalette.textSecondary
                            )
                        }
                    },
                    navigationIcon = {
                        IconButton(onClick = {
                            if (step > firstStep) step -= 1 else onNavigateUp()
                        }, enabled = !isProcessing) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                        }
                    },
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = SponsoredA11yPalette.formTopBar)
                )
                LinearProgressIndicator(
                    progress = { (step - firstStep + 1) / stepCount.toFloat() },
                    modifier = Modifier.fillMaxWidth()
                )
            }
        },
        bottomBar = {
            Surface(color = SponsoredA11yPalette.formTopBar, shadowElevation = 6.dp) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    stepError?.let { Text(it, color = MaterialTheme.colorScheme.error, fontWeight = FontWeight.SemiBold) }
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (step > firstStep) {
                            OutlinedButton(onClick = { stepError = null; step -= 1 }, enabled = !isProcessing, modifier = Modifier.weight(1f).height(50.dp)) {
                                Text("Back")
                            }
                        }
                        Button(
                            onClick = {
                                val error = validateStep(step)
                                stepError = error
                                if (error == null) {
                                    if (step < firstStep + stepCount - 1) step += 1 else publish()
                                }
                            },
                            enabled = !isProcessing,
                            modifier = Modifier.weight(1f).height(50.dp)
                        ) {
                            Text(
                                when {
                                    step < firstStep + stepCount - 1 -> "Next"
                                    isEditing -> "Save changes"
                                    selectedType.isFree -> "Post ad"
                                    else -> "Continue to payment"
                                },
                                fontWeight = FontWeight.Bold
                            )
                        }
                    }
                }
            }
        }
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                val logical = if (isEditing) step + 1 else step
                when (logical) {
                    0 -> {
                        Text("What are you posting?", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        BulletinAdType.entries.chunked(2).forEach { row ->
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                                row.forEach { option ->
                                    Surface(
                                        onClick = {
                                            type = option.raw
                                            if (option != BulletinAdType.DOCUMENT) documentState = ""
                                            stepError = null
                                        },
                                        modifier = Modifier.weight(1f),
                                        shape = RoundedCornerShape(16.dp),
                                        color = SponsoredA11yPalette.cardSurface,
                                        border = BorderStroke(if (type == option.raw) 2.dp else 1.dp, if (type == option.raw) option.tint else SponsoredA11yPalette.cardBorder)
                                    ) {
                                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Icon(option.icon, contentDescription = null, tint = option.tint)
                                            Text(option.title, fontWeight = FontWeight.Bold)
                                            Text(option.pickerSubtitle, style = MaterialTheme.typography.bodySmall, color = SponsoredA11yPalette.textSecondary)
                                            Text(if (option.isFree) "Free" else "Paid", style = MaterialTheme.typography.labelSmall, color = SponsoredA11yPalette.textSecondary)
                                        }
                                    }
                                }
                                if (row.size == 1) Spacer(Modifier.weight(1f))
                            }
                        }
                        if (selectedType == BulletinAdType.DOCUMENT && type == BulletinAdType.DOCUMENT.raw) {
                            Text("Did you lose it or find it?", fontWeight = FontWeight.SemiBold)
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                BulletinDocumentState.entries.forEach { state ->
                                    FilterChip(
                                        selected = documentState == state.raw,
                                        onClick = { documentState = state.raw },
                                        label = { Text(state.title) }
                                    )
                                }
                            }
                            if (isFoundDocument) {
                                Text(
                                    "To protect the owner, found documents are posted without photos and people reach you through in-app chat only.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = SponsoredA11yPalette.textSecondary
                                )
                            }
                        }
                    }
                    1 -> {
                        Text(if (isEditing) "Update the details" else "Tell people what happened", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        OutlinedTextField(title, { title = it.take(120) }, label = { Text("Title") }, placeholder = { Text(selectedType.titlePlaceholder) }, modifier = Modifier.fillMaxWidth())
                        if (isFoundDocument) {
                            Text("Use the first name and last initial only. Never post ID numbers.", style = MaterialTheme.typography.bodySmall, color = SponsoredA11yPalette.textSecondary)
                        }
                        OutlinedTextField(details, { details = it.take(2000) }, label = { Text("Description") }, placeholder = { Text(selectedType.descriptionPlaceholder) }, modifier = Modifier.fillMaxWidth(), minLines = 3)
                        OutlinedTextField(
                            locationName,
                            { locationName = it.take(200) },
                            label = { Text(selectedType.whereLabel(selectedDocument)) },
                            placeholder = { Text(selectedType.wherePlaceholder) },
                            modifier = Modifier.fillMaxWidth(),
                            trailingIcon = {
                                IconButton(onClick = {
                                    val granted = listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
                                        .any { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }
                                    if (granted) requestPlace()
                                    else locationPermission.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
                                }) {
                                    Icon(Icons.Default.MyLocation, contentDescription = "Use my current location")
                                }
                            }
                        )
                        if (locating) Text("Finding your location…", style = MaterialTheme.typography.bodySmall)
                        if (selectedType.usesDate) {
                            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                Text(selectedType.whenLabel, modifier = Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                                Switch(checked = includeDate, onCheckedChange = { includeDate = it })
                            }
                            if (includeDate) {
                                TextButton(onClick = {
                                    val cal = Calendar.getInstance().apply { timeInMillis = happenedAtMs }
                                    DatePickerDialog(
                                        context,
                                        { _, y, m, d ->
                                            cal.set(y, m, d)
                                            happenedAtMs = cal.timeInMillis
                                        },
                                        cal.get(Calendar.YEAR),
                                        cal.get(Calendar.MONTH),
                                        cal.get(Calendar.DAY_OF_MONTH)
                                    ).show()
                                }) { Text("Date: ${java.text.SimpleDateFormat("d MMM yyyy", Locale.getDefault()).format(java.util.Date(happenedAtMs))}") }
                            }
                            OutlinedTextField(timeNote, { timeNote = it.take(60) }, label = { Text("Time note") }, placeholder = { Text(if (selectedType == BulletinAdType.NOTICE) "8 am – 12 noon" else "Around 4 pm") }, modifier = Modifier.fillMaxWidth())
                        } else {
                            OutlinedTextField(timeNote, { timeNote = it.take(60) }, label = { Text("Hours") }, placeholder = { Text("Mon–Sat, 9 am – 6 pm") }, modifier = Modifier.fillMaxWidth())
                            OutlinedTextField(targetUrl, { targetUrl = it }, label = { Text("Website (optional)") }, placeholder = { Text("https://example.com") }, modifier = Modifier.fillMaxWidth())
                        }
                        if (!isFoundDocument) {
                            Text("Photos (optional)", fontWeight = FontWeight.SemiBold)
                            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                retainedMedia.forEachIndexed { index, media ->
                                    Box {
                                        AsyncImage(media.url, null, Modifier.size(84.dp).clip(RoundedCornerShape(14.dp)), contentScale = ContentScale.Crop)
                                        IconButton(onClick = { retainedMedia = retainedMedia.filterIndexed { i, _ -> i != index } }, modifier = Modifier.align(Alignment.TopEnd).size(28.dp)) {
                                            Icon(Icons.Default.Close, contentDescription = "Remove photo")
                                        }
                                    }
                                }
                                selectedMedia.forEachIndexed { index, media ->
                                    Box {
                                        AsyncImage(media.uri, null, Modifier.size(84.dp).clip(RoundedCornerShape(14.dp)), contentScale = ContentScale.Crop)
                                        IconButton(onClick = { selectedMedia = selectedMedia.filterIndexed { i, _ -> i != index } }, modifier = Modifier.align(Alignment.TopEnd).size(28.dp)) {
                                            Icon(Icons.Default.Close, contentDescription = "Remove photo")
                                        }
                                    }
                                }
                                if (photoCount < BULLETIN_PHOTO_LIMIT) {
                                    OutlinedButton(onClick = { photoPicker.launch("image/*") }, modifier = Modifier.size(84.dp)) { Text("Add") }
                                }
                            }
                            if (selectedType == BulletinAdType.DOCUMENT) {
                                Text("Cover or blur any ID numbers before you add a photo.", style = MaterialTheme.typography.bodySmall, color = SponsoredA11yPalette.textSecondary)
                            }
                        }
                    }
                    2 -> {
                        Text("How can people reach you?", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        ContactToggle("Chat", "Your number stays private", contactChat || isFoundDocument, enabled = !isFoundDocument) { contactChat = it }
                        ContactToggle("Call", null, contactCall && !isFoundDocument, enabled = !isFoundDocument) { contactCall = it }
                        ContactToggle("WhatsApp", null, contactWhatsApp && !isFoundDocument, enabled = !isFoundDocument) { contactWhatsApp = it }
                        if (isFoundDocument) {
                            Text("Found documents use in-app chat only, so scammers can't call you pretending to be the owner.", style = MaterialTheme.typography.bodySmall, color = SponsoredA11yPalette.textSecondary)
                        } else if (contactCall || contactWhatsApp) {
                            OutlinedTextField(phone, { phone = it.take(40) }, label = { Text("Phone number") }, placeholder = { Text("+233 24 123 4567") }, modifier = Modifier.fillMaxWidth())
                            Text("Include your country code so WhatsApp works. It's shown only on this ad.", style = MaterialTheme.typography.bodySmall, color = SponsoredA11yPalette.textSecondary)
                        }
                    }
                    else -> {
                        Text(if (isEditing) "Check your changes" else "How long should it stay up?", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        if (!isEditing) {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                BulletinDuration.entries.forEach { option ->
                                    FilterChip(selected = durationDays == option.days, onClick = { durationDays = option.days }, label = { Text(option.title) })
                                }
                            }
                            Text(
                                if (selectedType == BulletinAdType.NOTICE && includeDate)
                                    "Removed automatically after ${durationDays} days, or the day after the event if that's sooner."
                                else
                                    "Removed automatically after ${durationDays} days. You can mark it resolved sooner.",
                                style = MaterialTheme.typography.bodySmall,
                                color = SponsoredA11yPalette.textSecondary
                            )
                        } else {
                            existingAd?.bulletinExpiryLabel?.let {
                                Text("$it. Editing doesn't change when it comes down.", color = SponsoredA11yPalette.textSecondary)
                            }
                        }
                        Text("Preview", fontWeight = FontWeight.SemiBold, color = SponsoredA11yPalette.textSecondary)
                        BulletinAdCard(
                            ad = (existingAd ?: Advertisement()).copy(
                                title = title.ifBlank { selectedType.titlePlaceholder },
                                description = details,
                                locationName = locationName,
                                timeNote = timeNote,
                                adType = selectedType.raw,
                                documentState = selectedDocument?.raw.orEmpty(),
                                contactMethods = contactMethods(),
                                ownerPhone = phone,
                                status = "ACTIVE",
                            ),
                            isOwner = false,
                            bold = true,
                            onOpen = {}
                        )
                        if (!isEditing) {
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Text("Posting fee")
                                Text(
                                    when {
                                        selectedType.isFree -> "Free"
                                        feeSettingsUnavailable || publicFees?.adListingFeeUsd == null -> "Fee from settings"
                                        (publicFees.adListingFeeUsd ?: 0.0) <= 0.0 -> "Free"
                                        else -> "$${"%.2f".format(publicFees.adListingFeeUsd)}"
                                    },
                                    fontWeight = FontWeight.SemiBold
                                )
                            }
                            if (adFeeDue) {
                                PlatformFeePaymentSelector(
                                    kind = PlatformFeeKind.SPONSORED_AD,
                                    choice = adPayment,
                                    onChoiceChange = { adPayment = it },
                                    enabled = !isProcessing
                                )
                            }
                        }
                    }
                }
            }
            if (isProcessing) {
                SponsoredSubmittingOverlay(
                    progress = viewModel.submitUploadProgress.collectAsState().value,
                    canCancelUpload = true,
                    onCancel = viewModel::cancelActiveUpload,
                    label = if (isEditing) "Saving ad" else "Posting ad"
                )
            }
        }
    }
}

@Composable
private fun ContactToggle(
    title: String,
    subtitle: String?,
    checked: Boolean,
    enabled: Boolean,
    onChecked: (Boolean) -> Unit,
) {
    Surface(shape = RoundedCornerShape(14.dp), color = SponsoredA11yPalette.cardSurface, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.SemiBold)
                subtitle?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = SponsoredA11yPalette.textSecondary) }
            }
            Switch(checked = checked, onCheckedChange = onChecked, enabled = enabled)
        }
    }
}
