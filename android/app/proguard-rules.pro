# Conscrypt 的旧 Android 4.x 适配器引用；本应用最低 Android 7，不加载这些类。
-dontwarn com.android.org.conscrypt.SSLParametersImpl
-dontwarn org.apache.harmony.xnet.provider.jsse.SSLParametersImpl
# libadb 通过反射加载 Conscrypt，以使用远程无线调试的 TLS 1.3。
-keep class org.conscrypt.Conscrypt { public *; }
-keep class org.conscrypt.OpenSSLProvider { public <init>(...); }
