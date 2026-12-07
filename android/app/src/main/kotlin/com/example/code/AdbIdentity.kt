package com.example.code

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.jce.provider.BouncyCastleProvider
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.*
import java.math.BigInteger
import java.security.*
import java.security.cert.Certificate
import java.security.cert.CertificateFactory
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Date
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** ADB 需要 RSA 原始签名；身份仅在应用内保存，由 AndroidKeyStore AES-GCM 加密。 */
object AdbIdentity {
    @Synchronized fun load(context: Context): Pair<PrivateKey, Certificate> {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val alias = "mlink-adb-identity-wrap"
        if (!store.containsAlias(alias)) KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
        val wrappingKey = store.getKey(alias, null) as SecretKey
        val file = File(context.noBackupFilesDir, "adb-identity.enc")
        if (file.isFile) {
            val data = file.readBytes()
            require(data.size in 29..65536) { "ADB 身份文件无效" }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, wrappingKey, GCMParameterSpec(128, data.copyOfRange(0, 12)))
            DataInputStream(ByteArrayInputStream(cipher.doFinal(data.copyOfRange(12, data.size)))).use { input ->
                val size = input.readInt(); require(size in 1..16384)
                val key = ByteArray(size); input.readFully(key)
                val privateKey = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(key))
                key.fill(0)
                val cert = CertificateFactory.getInstance("X.509").generateCertificate(input)
                return Pair(privateKey, cert)
            }
        }
        val pair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
        val subject = X500Name("CN=MLink ADB")
        val cert = JcaX509CertificateConverter().getCertificate(JcaX509v3CertificateBuilder(
            subject, BigInteger(128, SecureRandom()), Date(System.currentTimeMillis() - 86400000),
            Date(System.currentTimeMillis() + 10L * 365 * 86400000), subject, pair.public)
            .build(JcaContentSignerBuilder("SHA256withRSA").setProvider(BouncyCastleProvider()).build(pair.private)))
        val output = ByteArrayOutputStream()
        DataOutputStream(output).use { it.writeInt(pair.private.encoded.size); it.write(pair.private.encoded); it.write(cert.encoded) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, wrappingKey) }
        val encrypted = cipher.doFinal(output.toByteArray())
        val partial = File(context.noBackupFilesDir, "adb-identity.partial")
        try { partial.writeBytes(cipher.iv + encrypted); check(partial.renameTo(file)) }
        finally { partial.delete() }
        return Pair(pair.private, cert)
    }
}
