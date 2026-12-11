package com.stridelikeaboss.core.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query

/**
 * The cache's queries. They block: [Cache] runs each on its own dispatcher
 * under one lock, so Room's suspend transactions and their thread hand-offs
 * are not needed.
 */
@Dao
internal interface CacheDao {
    @Query("SELECT * FROM cache_entry WHERE id = :id")
    fun entry(id: String): CacheEntry?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun put(entry: CacheEntry)

    /** Removes the entry and its children; returns how many rows went. */
    @Query("DELETE FROM cache_entry WHERE id = :id OR parent_id = :id")
    fun removeWithChildren(id: String): Int

    /** Removes the children of [parentId] stored under another generation. */
    @Query("DELETE FROM cache_entry WHERE parent_id = :parentId AND generation IS NOT :generation")
    fun removeOtherGenerations(parentId: String, generation: String?): Int

    /**
     * The top-level entries of [kind] past the newest [keep], newest first,
     * leaving out [stored], the one just written.
     */
    @Query(
        "SELECT id FROM cache_entry WHERE kind = :kind AND parent_id IS NULL AND id != :stored " +
            "ORDER BY fetched_at DESC, id LIMIT -1 OFFSET :keep"
    )
    fun overLimit(kind: String, stored: String, keep: Int): List<String>

    /** The ids of every top-level entry of [kind]. */
    @Query("SELECT id FROM cache_entry WHERE kind = :kind AND parent_id IS NULL")
    fun topLevel(kind: String): List<String>

    @Query("DELETE FROM cache_entry")
    fun clear()
}
