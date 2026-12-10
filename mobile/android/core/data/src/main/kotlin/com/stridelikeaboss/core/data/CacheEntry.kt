package com.stridelikeaboss.core.data

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * One whole API response as the server sent it, so a reader sees all of the
 * old answer or all of the new, never a mix (docs/android-cache.md).
 */
@Entity(
    tableName = "cache_entry",
    indices = [Index("parent_id"), Index("kind", "fetched_at")]
)
internal data class CacheEntry(
    @PrimaryKey val id: String,
    val kind: String,
    @ColumnInfo(name = "parent_id") val parentId: String?,
    val generation: String?,
    @ColumnInfo(name = "fetched_at") val fetchedAt: Long,
    val payload: String
)
