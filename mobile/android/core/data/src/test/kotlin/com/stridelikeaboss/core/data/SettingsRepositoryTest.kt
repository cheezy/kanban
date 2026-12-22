package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.Clock
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneOffset
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Reading the settings and the account: the mapping and the cache. */
@RunWith(AndroidJUnit4::class)
class SettingsRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `a load maps the server's settings`() = runTest {
        assertEquals(HELD, loaded(repository()))
    }

    @Test
    fun `the four switches the fixture leaves off can be on`() = runTest {
        val body = fixture(SETTINGS).replace(": false", ": true")

        assertEquals(PushEvent.entries.toSet(), loaded(repository(answering(SETTINGS, body))).on)
    }

    @Test
    fun `each switch is read from its own event`() = runTest {
        val read = PushEvent.entries.associateWith { event ->
            val body = fixture(SETTINGS)
                .replace(": true", ": false")
                .replace("\"${event.wire}\": false", "\"${event.wire}\": true")
            loaded(repository(answering(SETTINGS, body))).on
        }

        assertEquals(PushEvent.entries.associateWith { event -> setOf(event) }, read)
    }

    @Test
    fun `settings the screen showed are cached with their fetch time`() = runTest {
        val repository = repository()

        repository.load { _, _ -> true }

        assertEquals(CachedSettings(HELD, CacheRule.NOW), succeeds { repository.cached() })
    }

    @Test
    fun `settings the screen dropped are not cached`() = runTest {
        val repository = repository()

        repository.load { _, _ -> false }

        assertNull(succeeds { repository.cached() })
    }

    @Test
    fun `settings that set out before a wipe are not cached`() = runTest {
        val cache = rule.cache()
        val repository = repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache)

        assertEquals(SettingsLoad.Loaded, repository.load { _, _ -> true })
        assertNull(succeeds { repository.cached() })
    }

    @Test
    fun `an empty cache holds no settings and no account`() = runTest {
        val repository = repository()

        assertNull(succeeds { repository.cached() })
        assertNull(succeeds { repository.cachedAccount() })
    }

    @Test
    fun `a cache that cannot open holds no settings`() = runTest {
        assertNull(succeeds { repository(cache = closedCache()).cached() })
    }

    @Test
    fun `a cache that cannot open holds no account`() = runTest {
        assertNull(succeeds { repository(cache = closedCache()).cachedAccount() })
    }

    @Test
    fun `settings show when the cache cannot open`() = runTest {
        assertEquals(HELD, succeeds { loaded(repository(cache = closedCache())) })
    }

    @Test
    fun `a cached time the app cannot read counts as nothing cached`() = runTest {
        val cache = rule.cache()
        val body = fixture(SETTINGS).replace("\"22:00\"", "\"ten\"")
        cache.store(
            FixtureStrideApi(mapOf(SETTINGS to body)).getMyNotificationSettings(),
            CacheKey.notificationSettings,
            cache.epoch(),
            CacheRule.NOW
        )

        assertNull(succeeds { repository(cache = cache).cached() })
    }

    @Test
    fun `a saved change caches the settings the server answered`() = runTest {
        val body = fixture("updateMyNotificationSettings")
        val repository = repository(answering("updateMyNotificationSettings", body.replace("07:00", "06:15")))

        val save = repository.save(SettingsChange.End(LocalTime.of(6, 15)))

        val saved = (save as SettingsSave.Saved).settings
        assertEquals(LocalTime.of(6, 15), saved.quietEnd)
        assertEquals(CachedSettings(saved, CacheRule.NOW), succeeds { repository.cached() })
    }

    @Test
    fun `a change is saved when the cache cannot open`() = runTest {
        val save = succeeds { repository(cache = closedCache()).save(SettingsChange.Zone("Asia/Tokyo")) }

        assertEquals(CacheRule.NOW, (save as SettingsSave.Saved).savedAt)
    }

    @Test
    fun `no network fails a load`() = runTest {
        val repository = repository(FixtureStrideApi(unreachable = setOf(SETTINGS)))

        assertEquals(SettingsLoad.Failed, repository.load { _, _ -> true })
    }

    @Test
    fun `the account is the person, their Organization and this device`() = runTest {
        val expected = SettingsAccount(
            name = "Alex Example",
            organization = "Example Co",
            device = "iPhone16,2",
            signedInAt = Instant.parse("2026-11-02T08:15:00Z"),
            adminCanSignOut = false
        )

        assertEquals(expected, repository().account())
    }

    @Test
    fun `a device with no model goes by its name`() = runTest {
        val body = fixture(ME).replace("\"model\": \"iPhone16,2\"", "\"model\": null")

        assertEquals("Alex's iPhone", repository(answering(ME, body)).account()?.device)
    }

    @Test
    fun `an Organization's member can be signed out by the admin`() = runTest {
        val body = fixture(ME).replace("org_admin", "member")

        assertEquals(true, repository(answering(ME, body)).account()?.adminCanSignOut)
    }

    @Test
    fun `a role the app does not know is not an admin`() = runTest {
        val body = fixture(ME).replace("org_admin", "brand_new_role")

        assertEquals(true, repository(answering(ME, body)).account()?.adminCanSignOut)
    }

    @Test
    fun `a person outside an Organization has no admin`() = runTest {
        val body = fixture(ME).replace(Regex("\"organization\": \\{[^}]*\\}"), "\"organization\": null")

        val account = repository(answering(ME, body)).account()

        assertNull(account?.organization)
        assertEquals(false, account?.adminCanSignOut)
    }

    @Test
    fun `the account is cached`() = runTest {
        val repository = repository()

        val account = repository.account()

        assertEquals(account, succeeds { repository.cachedAccount() })
    }

    @Test
    fun `an account that set out before a wipe is not cached`() = runTest {
        val cache = rule.cache()
        val repository = repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache)

        repository.account()

        assertNull(succeeds { repository.cachedAccount() })
    }

    @Test
    fun `no network gives no account`() = runTest {
        assertNull(repository(FixtureStrideApi(unreachable = setOf(ME))).account())
    }

    @Test
    fun `the network state comes from the device`() = runTest {
        assertEquals(listOf(true, false), repository(network = flowOf(true, false)).online().toList())
    }

    private suspend fun loaded(repository: SettingsRepository): PushSettings {
        var shown: PushSettings? = null
        val load = repository.load { settings, _ ->
            shown = settings
            true
        }
        assertEquals(SettingsLoad.Loaded, load)
        return requireNotNull(shown)
    }

    private fun closedCache(): Cache =
        rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

    private fun answering(operation: String, body: String) = FixtureStrideApi(mapOf(operation to body))

    private fun repository(
        api: FixtureStrideApi = FixtureStrideApi(),
        cache: Cache = rule.cache(),
        network: Flow<Boolean> = emptyFlow()
    ): SettingsRepository = SettingsRepository(
        api = api,
        cache = cache,
        network = network,
        clock = Clock.fixed(CacheRule.NOW, ZoneOffset.UTC)
    )

    private fun fixture(operation: String): String = requireNotNull(javaClass.getResource("/$operation.json")) {
        "no $operation fixture"
    }.readText()

    /** Wipes from inside the fake's call, which is not suspending, as a sign-out between the epoch and the store. */
    private fun Cache.wipeBlocking() {
        kotlinx.coroutines.runBlocking { wipe() } // lesson-ok: a test fake's synchronous hook
    }

    private companion object {
        const val SETTINGS = "getMyNotificationSettings"
        const val ME = "getMe"

        /** What the shared fixture holds: the four that block, and mentions. */
        val HELD = PushSettings(
            on = NotifyMode.DECISIONS.events + PushEvent.MENTIONED,
            quietHoursEnabled = true,
            quietStart = LocalTime.of(22, 0),
            quietEnd = LocalTime.of(7, 0),
            timeZone = "Europe/London"
        )
    }
}
