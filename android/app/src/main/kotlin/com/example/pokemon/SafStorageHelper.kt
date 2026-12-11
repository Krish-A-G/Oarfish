package com.example.pokemon

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.provider.DocumentsContract
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.ArrayDeque

/**
 * Storage Access Framework (SAF) document tree helper backed directly by Android's
 * native DocumentsContract & ContentResolver (minSdk 24+, zero extra dependencies).
 *
 * Handles:
 * - Persistent folder permission validation
 * - Background non-blocking ROM & save scanning (without copying ROMs or loading full ROMs into RAM)
 * - Partial byte-range reads for headers & NDS banner icons
 * - Safe atomic/backup-protected save writes directly into the user's ROM folder
 */
object SafStorageHelper {
    const val SAF_SAVE_PREFIX = "safsave::"
    @Volatile
    var lastError: String = ""

    data class SafSaveTarget(
        val treeUri: String,
        val parentDocId: String,
        val fileName: String,
    )

    fun isSafSaveRef(ref: String?): Boolean {
        return ref != null && ref.startsWith(SAF_SAVE_PREFIX)
    }

    fun parseSafSaveRef(ref: String): SafSaveTarget? {
        if (!isSafSaveRef(ref)) return null
        val body = ref.removePrefix(SAF_SAVE_PREFIX)
        val parts = body.split("::")
        if (parts.size != 3) return null
        return SafSaveTarget(
            treeUri = Uri.decode(parts[0]),
            parentDocId = Uri.decode(parts[1]),
            fileName = Uri.decode(parts[2]),
        )
    }

    fun checkFolderAccess(context: Context, treeUriStr: String): Map<String, Any?> {
        return try {
            val treeUri = Uri.parse(treeUriStr)
            val perms = context.contentResolver.persistedUriPermissions
            val hasPerm = perms.any {
                it.uri == treeUri && it.isReadPermission && it.isWritePermission
            }
            if (!hasPerm) {
                return mapOf(
                    "accessible" to false,
                    "error" to "Read/write permission for the selected ROM folder was revoked."
                )
            }
            val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
            val rootDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
            val info = querySingleDocument(context.contentResolver, rootDocUri)
            if (info == null) {
                mapOf(
                    "accessible" to false,
                    "error" to "Selected ROM folder could not be found or is unavailable."
                )
            } else {
                mapOf(
                    "accessible" to true,
                    "displayName" to (info["displayName"] ?: "ROM Folder"),
                    "rootDocId" to rootDocId
                )
            }
        } catch (t: Throwable) {
            mapOf(
                "accessible" to false,
                "error" to (t.message ?: "Selected ROM folder is inaccessible.")
            )
        }
    }

    fun scanFolder(
        context: Context,
        treeUriStr: String,
        includeSubfolders: Boolean,
    ): List<Map<String, Any?>> {
        val resolver = context.contentResolver
        val treeUri = Uri.parse(treeUriStr)
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val results = mutableListOf<Map<String, Any?>>()

        // Pair(docId, relativeFolderPath)
        val queue = ArrayDeque<Pair<String, String>>()
        val visited = HashSet<String>()
        queue.add(Pair(rootDocId, ""))

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )

        while (queue.isNotEmpty()) {
            val (currentDocId, relFolder) = queue.removeFirst()
            if (!visited.add(currentDocId)) continue

            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, currentDocId)
            var cursor: Cursor? = null
            try {
                cursor = resolver.query(childrenUri, projection, null, null, null)
                if (cursor == null) continue

                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val mtimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                while (cursor.moveToNext()) {
                    val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                    val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                    val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else ""
                    val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                    val mtime = if (mtimeIdx >= 0 && !cursor.isNull(mtimeIdx)) cursor.getLong(mtimeIdx) else 0L

                    if (docId == null || name == null) continue
                    // Skip hidden / Oarfish staging temp / backup files during library scan
                    if (name.startsWith(".")) continue

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (includeSubfolders) {
                            val nextRel = if (relFolder.isEmpty()) name else "$relFolder/$name"
                            queue.add(Pair(docId, nextRel))
                        }
                        continue
                    }

                    val lower = name.lowercase()
                    val isRom = lower.endsWith(".gba") || lower.endsWith(".nds")
                    val isSave = lower.endsWith(".sav") || lower.endsWith(".dsv")
                    if (!isRom && !isSave) continue

                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId).toString()
                    val relPath = if (relFolder.isEmpty()) name else "$relFolder/$name"
                    results.add(
                        mapOf(
                            "docId" to docId,
                            "docUri" to docUri,
                            "parentDocId" to currentDocId,
                            "displayName" to name,
                            "relativePath" to relPath,
                            "relativeFolder" to relFolder,
                            "sizeBytes" to size,
                            "lastModifiedMs" to mtime,
                            "isRom" to isRom,
                        )
                    )
                }
            } finally {
                try {
                    cursor?.close()
                } catch (_: Throwable) {}
            }
        }
        return results
    }

    fun scanSingleParentFolder(
        context: Context,
        treeUriStr: String,
        parentDocId: String,
    ): List<Map<String, Any?>> {
        val resolver = context.contentResolver
        val treeUri = Uri.parse(treeUriStr)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val results = mutableListOf<Map<String, Any?>>()

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )

        var cursor: Cursor? = null
        try {
            cursor = resolver.query(childrenUri, projection, null, null, null) ?: return results
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            val mtimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

            while (cursor.moveToNext()) {
                val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else ""
                val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                val mtime = if (mtimeIdx >= 0 && !cursor.isNull(mtimeIdx)) cursor.getLong(mtimeIdx) else 0L
                if (docId == null || name == null || mime == DocumentsContract.Document.MIME_TYPE_DIR) continue

                val lower = name.lowercase()
                if (!lower.endsWith(".sav") && !lower.endsWith(".dsv")) continue

                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId).toString()
                results.add(
                    mapOf(
                        "docId" to docId,
                        "docUri" to docUri,
                        "parentDocId" to parentDocId,
                        "displayName" to name,
                        "sizeBytes" to size,
                        "lastModifiedMs" to mtime,
                    )
                )
            }
        } finally {
            try {
                cursor?.close()
            } catch (_: Throwable) {}
        }
        return results
    }

    fun readBytes(context: Context, docUriStr: String, offset: Long, length: Int): ByteArray? {
        return try {
            val uri = Uri.parse(docUriStr)
            context.contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                FileInputStream(pfd.fileDescriptor).use { fis ->
                    if (offset > 0) {
                        val channel = fis.channel
                        if (offset >= channel.size()) return ByteArray(0)
                        channel.position(offset)
                    }
                    if (length <= 0) {
                        val baos = ByteArrayOutputStream()
                        val buf = ByteArray(16384)
                        while (true) {
                            val r = fis.read(buf)
                            if (r <= 0) break
                            baos.write(buf, 0, r)
                        }
                        baos.toByteArray()
                    } else {
                        val out = ByteArray(length)
                        var total = 0
                        while (total < length) {
                            val r = fis.read(out, total, length - total)
                            if (r <= 0) break
                            total += r
                        }
                        if (total == length) out else out.copyOf(total)
                    }
                }
            }
        } catch (t: Throwable) {
            lastError = t.message ?: "Failed reading document bytes."
            null
        }
    }

    fun readSafSaveWithStatus(context: Context, safRef: String): Map<String, Any?> {
        lastError = ""
        val target = parseSafSaveRef(safRef)
        if (target == null) {
            lastError = "Invalid SAF save reference: $safRef"
            Log.e("OarfishSAF", lastError)
            return mapOf("status" to "error", "error" to lastError)
        }
        val treeUri = Uri.parse(target.treeUri)
        val perms = context.contentResolver.persistedUriPermissions
        val hasReadPerm = perms.any { it.uri == treeUri && it.isReadPermission }
        if (!hasReadPerm) {
            lastError = "ROM folder permission was revoked. Please reselect your ROM folder."
            Log.e("OarfishSAF", "readSafSaveWithStatus denied: $lastError file=${target.fileName}")
            return mapOf("status" to "permissionDenied", "error" to lastError)
        }

        val lookup = try {
            findChildByNameChecked(context.contentResolver, treeUri, target.parentDocId, target.fileName)
        } catch (sec: SecurityException) {
            lastError = sec.message ?: "SAF read permission denied for ${target.fileName}."
            Log.e("OarfishSAF", "readSafSaveWithStatus security error: $lastError")
            return mapOf("status" to "permissionDenied", "error" to lastError)
        } catch (t: Throwable) {
            lastError = t.message ?: "Failed querying ROM folder for ${target.fileName}."
            Log.e("OarfishSAF", "readSafSaveWithStatus query error: $lastError")
            return mapOf("status" to "error", "error" to lastError)
        }

        val existingUri = lookup.uri
        if (existingUri == null) {
            if (!lookup.querySucceeded) {
                lastError = "ROM folder storage provider did not respond while checking ${target.fileName}."
                Log.e("OarfishSAF", "readSafSaveWithStatus provider error: $lastError")
                return mapOf("status" to "error", "error" to lastError)
            }
            Log.i("OarfishSAF", "readSafSaveWithStatus: no save file found for ${target.fileName} (fresh instance)")
            return mapOf("status" to "missing")
        }

        val bytes = readBytes(context, existingUri.toString(), 0L, -1)
        if (bytes == null) {
            if (lastError.isEmpty()) {
                lastError = "Failed reading ${target.fileName} from SAF storage."
            }
            Log.e("OarfishSAF", "readSafSaveWithStatus read failure: $lastError")
            return mapOf("status" to "error", "error" to lastError)
        }
        Log.i("OarfishSAF", "readSafSaveWithStatus: file=${target.fileName} uri=$existingUri bytes=${bytes.size}")
        return mapOf("status" to "found", "bytes" to bytes)
    }

    fun readSafSaveBytes(context: Context, safRef: String): ByteArray? {
        val result = readSafSaveWithStatus(context, safRef)
        return if (result["status"] == "found") result["bytes"] as? ByteArray else null
    }

    fun writeSafSaveBytes(context: Context, safRef: String, bytes: ByteArray): Boolean {
        val target = parseSafSaveRef(safRef)
        if (target == null) {
            lastError = "Invalid SAF save reference."
            return false
        }
        return writeFileAtomic(context, target.treeUri, target.parentDocId, target.fileName, bytes)
    }

    fun writeFileAtomic(
        context: Context,
        treeUriStr: String,
        parentDocId: String,
        fileName: String,
        bytes: ByteArray,
    ): Boolean {
        if (bytes.isEmpty()) {
            lastError = "Refusing to overwrite $fileName with 0 bytes."
            return false
        }
        val resolver = context.contentResolver
        val treeUri = Uri.parse(treeUriStr)

        // Verify persisted folder write permission before attempting write
        val perms = resolver.persistedUriPermissions
        val hasWritePerm = perms.any { it.uri == treeUri && it.isReadPermission && it.isWritePermission }
        if (!hasWritePerm) {
            lastError = "ROM folder write permission is missing or was revoked."
            return false
        }

        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
        val tempName = "$fileName.oarfish_tmp"
        val backupName = "$fileName.oarfish_bak"

        // Clean up any stale temp from a previous interrupted write (leave .bak intact until verified)
        findChildByName(resolver, treeUri, parentDocId, tempName)?.let { staleTmp ->
            try {
                DocumentsContract.deleteDocument(resolver, staleTmp)
            } catch (_: Throwable) {}
        }

        var tmpUri: Uri? = null
        try {
            tmpUri = DocumentsContract.createDocument(resolver, parentDocUri, "application/octet-stream", tempName)
            if (tmpUri == null) {
                lastError = "Document provider failed to create temp file for $fileName."
                return false
            }

            if (!writeAndSyncUri(resolver, tmpUri, bytes)) {
                try { DocumentsContract.deleteDocument(resolver, tmpUri) } catch (_: Throwable) {}
                return false
            }

            val writtenTmpSize = queryDocumentSize(resolver, tmpUri)
            if (writtenTmpSize != bytes.size.toLong()) {
                lastError = "Temp save verification failed ($writtenTmpSize != ${bytes.size} bytes)."
                try { DocumentsContract.deleteDocument(resolver, tmpUri) } catch (_: Throwable) {}
                return false
            }

            val existingTarget = findChildByName(resolver, treeUri, parentDocId, fileName)
            if (existingTarget != null) {
                // Step A: Preserve existing valid save inside backup while replacing
                findChildByName(resolver, treeUri, parentDocId, backupName)?.let { oldBak ->
                    try { DocumentsContract.deleteDocument(resolver, oldBak) } catch (_: Throwable) {}
                }

                var bakUri: Uri? = null
                try {
                    bakUri = DocumentsContract.renameDocument(resolver, existingTarget, backupName)
                } catch (_: Throwable) {
                    bakUri = null
                }

                if (bakUri != null) {
                    var renamedNew: Uri? = null
                    try {
                        renamedNew = DocumentsContract.renameDocument(resolver, tmpUri, fileName)
                    } catch (_: Throwable) {
                        renamedNew = null
                    }
                    if (renamedNew != null && queryDocumentSize(resolver, renamedNew) == bytes.size.toLong()) {
                        try { DocumentsContract.deleteDocument(resolver, bakUri) } catch (_: Throwable) {}
                        lastError = ""
                        return true
                    } else {
                        // Roll back previous valid save immediately!
                        try { DocumentsContract.renameDocument(resolver, bakUri, fileName) } catch (_: Throwable) {}
                        try { DocumentsContract.deleteDocument(resolver, tmpUri) } catch (_: Throwable) {}
                        lastError = "Atomic SAF rename failed for $fileName; previous valid save preserved."
                        return false
                    }
                } else {
                    // Fallback when provider disallows renameDocument: back up bytes first, then overwrite in place & sync
                    val oldBytes = readBytes(context, existingTarget.toString(), 0L, -1)
                    if (oldBytes != null && oldBytes.isNotEmpty()) {
                        val safeBak = DocumentsContract.createDocument(resolver, parentDocUri, "application/octet-stream", backupName)
                        if (safeBak != null) {
                            writeAndSyncUri(resolver, safeBak, oldBytes)
                            bakUri = safeBak
                        }
                    }

                    val overwrote = writeAndSyncUri(resolver, existingTarget, bytes) &&
                        queryDocumentSize(resolver, existingTarget) == bytes.size.toLong()
                    try { DocumentsContract.deleteDocument(resolver, tmpUri) } catch (_: Throwable) {}
                    if (overwrote) {
                        if (bakUri != null) {
                            try { DocumentsContract.deleteDocument(resolver, bakUri) } catch (_: Throwable) {}
                        }
                        lastError = ""
                        return true
                    } else {
                        if (oldBytes != null && oldBytes.isNotEmpty()) {
                            writeAndSyncUri(resolver, existingTarget, oldBytes)
                        }
                        lastError = "Failed overwriting $fileName in SAF folder."
                        return false
                    }
                }
            } else {
                // New file: rename tmp -> final fileName
                var createdUri: Uri? = null
                try {
                    createdUri = DocumentsContract.renameDocument(resolver, tmpUri, fileName)
                } catch (_: Throwable) {
                    createdUri = null
                }
                if (createdUri != null && queryDocumentSize(resolver, createdUri) == bytes.size.toLong()) {
                    lastError = ""
                    return true
                }
                // Fallback: create directly and delete tmp
                val directUri = DocumentsContract.createDocument(resolver, parentDocUri, "application/octet-stream", fileName)
                val ok = directUri != null && writeAndSyncUri(resolver, directUri, bytes) &&
                    queryDocumentSize(resolver, directUri) == bytes.size.toLong()
                try { DocumentsContract.deleteDocument(resolver, tmpUri) } catch (_: Throwable) {}
                if (!ok) {
                    lastError = "Failed creating $fileName in SAF folder."
                } else {
                    lastError = ""
                }
                return ok
            }
        } catch (t: Throwable) {
            if (tmpUri != null) {
                try { DocumentsContract.deleteDocument(resolver, tmpUri) } catch (_: Throwable) {}
            }
            lastError = t.message ?: "SAF write failed for $fileName."
            return false
        }
    }

    fun deleteDocumentByUri(context: Context, docUriStr: String): Boolean {
        return try {
            val uri = Uri.parse(docUriStr)
            DocumentsContract.deleteDocument(context.contentResolver, uri)
        } catch (t: Throwable) {
            lastError = t.message ?: "Failed deleting document."
            false
        }
    }

    fun deleteSafSaveIfExists(context: Context, safRef: String): Boolean {
        val target = parseSafSaveRef(safRef) ?: return false
        val treeUri = Uri.parse(target.treeUri)
        val uri = findChildByName(context.contentResolver, treeUri, target.parentDocId, target.fileName)
            ?: return true
        return try {
            DocumentsContract.deleteDocument(context.contentResolver, uri)
        } catch (t: Throwable) {
            lastError = t.message ?: "Failed deleting SAF save file."
            false
        }
    }

    fun openRomFd(context: Context, romUriStr: String): Int {
        return try {
            val uri = Uri.parse(romUriStr)
            val pfd = context.contentResolver.openFileDescriptor(uri, "r") ?: return -1
            pfd.detachFd()
        } catch (t: Throwable) {
            lastError = t.message ?: "Failed opening ROM descriptor."
            -1
        }
    }

    private fun writeAndSyncUri(resolver: ContentResolver, uri: Uri, bytes: ByteArray): Boolean {
        return try {
            val pfd = try {
                resolver.openFileDescriptor(uri, "wt")
            } catch (_: Throwable) {
                resolver.openFileDescriptor(uri, "w")
            } ?: run {
                lastError = "Document provider returned null descriptor."
                return false
            }
            pfd.use { descriptor ->
                FileOutputStream(descriptor.fileDescriptor).use { fos ->
                    try {
                        fos.channel.truncate(0)
                    } catch (_: Throwable) {}
                    fos.write(bytes)
                    fos.flush()
                    fos.fd.sync()
                }
            }
            true
        } catch (t: Throwable) {
            lastError = t.message ?: "Write error on document descriptor."
            false
        }
    }

    private data class ChildLookupResult(
        val uri: Uri?,
        val querySucceeded: Boolean,
    )

    private fun findChildByNameChecked(
        resolver: ContentResolver,
        treeUri: Uri,
        parentDocId: String,
        targetName: String,
    ): ChildLookupResult {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        )
        var cursor: Cursor? = null
        try {
            cursor = resolver.query(childrenUri, projection, null, null, null)
                ?: return ChildLookupResult(uri = null, querySucceeded = false)
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                if (docId != null && name != null && name.equals(targetName, ignoreCase = true)) {
                    return ChildLookupResult(
                        uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId),
                        querySucceeded = true,
                    )
                }
            }
            return ChildLookupResult(uri = null, querySucceeded = true)
        } finally {
            try { cursor?.close() } catch (_: Throwable) {}
        }
    }

    private fun findChildByName(
        resolver: ContentResolver,
        treeUri: Uri,
        parentDocId: String,
        targetName: String,
    ): Uri? {
        return try {
            findChildByNameChecked(resolver, treeUri, parentDocId, targetName).uri
        } catch (_: Throwable) {
            null
        }
    }

    private fun querySingleDocument(resolver: ContentResolver, docUri: Uri): Map<String, Any?>? {
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_SIZE,
        )
        var cursor: Cursor? = null
        return try {
            cursor = resolver.query(docUri, projection, null, null, null)
            if (cursor == null || !cursor.moveToFirst()) return null
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            mapOf(
                "displayName" to (if (nameIdx >= 0) cursor.getString(nameIdx) else null),
            )
        } catch (_: Throwable) {
            null
        } finally {
            try { cursor?.close() } catch (_: Throwable) {}
        }
    }

    private fun queryDocumentSize(resolver: ContentResolver, docUri: Uri): Long {
        val projection = arrayOf(DocumentsContract.Document.COLUMN_SIZE)
        var cursor: Cursor? = null
        return try {
            cursor = resolver.query(docUri, projection, null, null, null)
            if (cursor == null || !cursor.moveToFirst()) return -1L
            val idx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            if (idx >= 0 && !cursor.isNull(idx)) cursor.getLong(idx) else -1L
        } catch (_: Throwable) {
            -1L
        } finally {
            try { cursor?.close() } catch (_: Throwable) {}
        }
    }
}
