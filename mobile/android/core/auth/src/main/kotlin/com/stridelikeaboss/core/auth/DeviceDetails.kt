package com.stridelikeaboss.core.auth

/**
 * What the server records about this device when it signs in. The app fills it
 * in from the system; the authorize page gets the name and class, and the
 * token exchange the rest. Build one with [of], which makes every field one
 * the server takes.
 */
public class DeviceDetails private constructor(
    /** Shown on the web's confirmation page and in the list of devices. */
    public val name: String,
    public val deviceClass: DeviceClass,
    public val model: String?,
    public val osVersion: String?,
    public val appVersion: String?,
    /** A BCP 47 tag, such as `fr-CA`. */
    public val locale: String?,
    /** A time zone database name, such as `Europe/Paris`. */
    public val timeZone: String?
) {
    internal val authorize: AuthorizeDevice get() = AuthorizeDevice(name, deviceClass)

    public companion object {
        /** The name sent when neither the device's name nor its model has anything that shows. */
        internal const val PRODUCT = "Android"

        /**
         * The name loses its control, direction and other invisible format
         * characters, keeping the joiners and tags emoji are written with, and
         * every field is cut to 255 code points without splitting a character.
         * A [name] with nothing that shows becomes the [model], and a model
         * like that the product's name.
         */
        public fun of(
            name: String?,
            deviceClass: DeviceClass,
            model: String? = null,
            osVersion: String? = null,
            appVersion: String? = null,
            locale: String? = null,
            timeZone: String? = null
        ): DeviceDetails = DeviceDetails(
            name = name?.let(DeviceName::shown) ?: model?.let(DeviceName::shown) ?: PRODUCT,
            deviceClass = deviceClass,
            model = model?.let(DeviceName::limited),
            osVersion = osVersion?.let(DeviceName::limited),
            appVersion = appVersion?.let(DeviceName::limited),
            locale = locale?.let(DeviceName::limited),
            timeZone = timeZone?.let(DeviceName::limited)
        )
    }
}
