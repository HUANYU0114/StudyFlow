package app.studyflow.mobile

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Bundle
import org.json.JSONObject
import java.io.File

// Separate process: closing a platform SQLite fd must not release Drift's locks.
// Never create, upgrade or repair the user database, even on a read error.
class TodoCheckProvider : ContentProvider() {
    override fun onCreate() = true
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        require(method == "current" && arg != null && extras != null)
        val file = File(requireNotNull(context).filesDir, "studyflow.sqlite")
        val flags = SQLiteDatabase.OPEN_READONLY or SQLiteDatabase.NO_LOCALIZED_COLLATORS
        val valid = SQLiteDatabase.openDatabase(file.path, null, flags, { _ -> }).use { db ->
            db.rawQuery(
                """SELECT revision, updated_at_utc_ms, completions, "repeat", starts_at_utc_ms
                   FROM local_items WHERE id=? AND kind='todo' AND deleted_at_utc_ms IS NULL""",
                arrayOf(arg)
            ).use { row ->
                row.moveToFirst() &&
                    row.getLong(0) == extras.getLong("revision") &&
                    row.getLong(1) == extras.getLong("updated") &&
                    !JSONObject(row.getString(2)).has(if (row.isNull(3)) "" else extras.getString("day")!!) &&
                    (!row.isNull(3) || row.isNull(4) || row.getLong(4) == extras.getLong("event"))
            }
        }
        return Bundle().apply { putBoolean("current", valid) }
    }
    override fun getType(uri: Uri): String? = null
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}
