package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.models.UserDeviceResponse
import java.io.File
import java.util.jar.JarFile
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the app's `proguard-rules.pro` leaves to kotlinx.serialization: R8 keeps
 * the serializer of a class marked `@Serializable`, through the rules the
 * library ships, so the release build still reads and writes the generated models.
 */
class ReleaseSerializersTest {
    @Test
    fun `kotlinx serialization ships the R8 rules that keep a companion's serializer`() {
        val rules = shippedRules()

        assertTrue(rules, KEEPS_COMPANION in rules)
        assertTrue(rules, KEEPS_SERIALIZER in rules)
        assertTrue(rules, "-keepattributes RuntimeVisibleAnnotations" in rules)
    }

    @Test
    fun `every generated model is marked Serializable, so the shipped rules reach it`() {
        val models = generatedModels()

        assertTrue("${models.size} models", models.size > 100)
        assertEquals(emptyList<String>(), models.filterNot(::isSerializable).map { it.simpleName })
    }

    private fun isSerializable(model: Class<*>) = model.isAnnotationPresent(Serializable::class.java)

    private fun shippedRules(): String = javaClass.classLoader!!
        .getResources("META-INF/com.android.tools/r8/kotlinx-serialization-common.pro")
        .toList()
        .joinToString("\n") { it.readText().replace("\r\n", "\n") }

    private fun generatedModels(): List<Class<*>> {
        val known = UserDeviceResponse::class.java
        val classes = File(known.protectionDomain!!.codeSource.location.toURI())
        val folder = known.packageName.replace('.', '/') + "/"
        return JarFile(classes).use { jar -> jar.entries().toList().map { it.name } }
            .filter { it.startsWith(folder) && it.endsWith(".class") && '$' !in it }
            .map { Class.forName(it.removeSuffix(".class").replace('/', '.')) }
    }

    private companion object {
        val KEEPS_COMPANION =
            """
            |-keepclassmembers @kotlinx.serialization.Serializable class ** {
            |    static ** Companion;
            """.trimMargin()

        val KEEPS_SERIALIZER =
            """
            |-if @kotlinx.serialization.Serializable class ** {
            |    static **$* *;
            |}
            |-keepclassmembers class <2>$<3> {
            |    kotlinx.serialization.KSerializer serializer(...);
            |}
            """.trimMargin()
    }
}
