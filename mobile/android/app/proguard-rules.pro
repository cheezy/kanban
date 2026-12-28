# What R8 must keep in the release build beyond the rules the libraries ship.
#
# The generated API client (core:network) needs no rule here: its models are
# @Serializable, and kotlinx.serialization ships rules that keep a serializer
# for each class R8 keeps.

# JavaPhoenixClient, which carries the live updates, reads each message with
# Gson through an anonymous TypeToken. Neither library ships a rule, and R8
# drops the generic signature of a class no rule keeps, so Gson would no longer
# know what to read. These two rules are Gson's own from release 2.11.
-keep,allowobfuscation class com.google.gson.reflect.TypeToken
-keep,allowobfuscation class * extends com.google.gson.reflect.TypeToken
