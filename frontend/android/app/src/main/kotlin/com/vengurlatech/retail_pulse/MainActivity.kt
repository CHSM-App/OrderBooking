package com.vengurlatech.retail_pulse

import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/// Channel "retailpulse/native" (lib/services/whatsapp.dart,
/// lib/services/print/thermal_printer.dart, lib/data/repositories/invoice_impl.dart):
///  - deviceId: Settings.Secure.ANDROID_ID (kept across reinstalls).
///  - sendPdf {path, phone?, text?}: the PDF into WhatsApp (then WhatsApp
///    Business), in the phone's chat when it honours "jid"; false when neither
///    is installed.
///  - usbPrinters: [{address: "vendorId:productId", name}] of attached printers.
///  - usbPrint {address, bytes}: asks for USB access, then a bulk transfer to
///    the printer's OUT endpoint.
class MainActivity : FlutterActivity() {
    private val usb by lazy { getSystemService(Context.USB_SERVICE) as UsbManager }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "retailpulse/native").setMethodCallHandler { call, result ->
            when (call.method) {
                // This app's id on this phone: it outlives a reinstall (and cleared data), so
                // the phone keeps its bill number series (lib/data/repositories/invoice_impl.dart).
                "deviceId" -> result.success(Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID))
                "sendPdf" -> result.success(sendPdf(call.argument<String>("path")!!, call.argument("phone"), call.argument("text")))
                "usbPrinters" -> result.success(usb.deviceList.values.filter { port(it) != null }.map {
                    mapOf("address" to "${it.vendorId}:${it.productId}", "name" to (it.productName ?: it.deviceName))
                })
                "usbPrint" -> {
                    val device = usb.deviceList.values.firstOrNull { "${it.vendorId}:${it.productId}" == call.argument<String>("address") }
                        ?: return@setMethodCallHandler result.error("usb", "USB printer not connected", null)
                    val bytes = call.argument<ByteArray>("bytes")!!
                    withPermission(device) { granted ->
                        if (!granted) return@withPermission result.error("usb", "USB access to the printer was not allowed", null)
                        // bulkTransfer blocks: off the UI thread, reply on it.
                        Thread {
                            val err = try { write(device, bytes); null } catch (e: Exception) { e.message ?: "USB print failed" }
                            runOnUiThread { if (err == null) result.success(true) else result.error("usb", err, null) }
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun sendPdf(path: String, phone: String?, text: String?): Boolean {
        // The existing provider (AndroidManifest.xml, res/xml/file_paths.xml covers the cache dir).
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", File(path))
        for (pkg in listOf("com.whatsapp", "com.whatsapp.w4b")) {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/pdf"
                setPackage(pkg)
                putExtra(Intent.EXTRA_STREAM, uri)
                if (text != null) putExtra(Intent.EXTRA_TEXT, text)
                if (phone != null) putExtra("jid", "$phone@s.whatsapp.net")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            try {
                startActivity(intent)
                return true
            } catch (e: ActivityNotFoundException) {
            }
        }
        return false
    }

    /// The printer interface (class 7) and its bulk OUT endpoint. Some cheap
    /// printers report a vendor-specific class (0xFF) instead, so that counts too.
    private fun port(device: UsbDevice): Pair<UsbInterface, UsbEndpoint>? {
        for (i in 0 until device.interfaceCount) {
            val intf = device.getInterface(i)
            if (intf.interfaceClass != UsbConstants.USB_CLASS_PRINTER && intf.interfaceClass != UsbConstants.USB_CLASS_VENDOR_SPEC) continue
            for (e in 0 until intf.endpointCount) {
                val ep = intf.getEndpoint(e)
                if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK && ep.direction == UsbConstants.USB_DIR_OUT) return intf to ep
            }
        }
        return null
    }

    private fun withPermission(device: UsbDevice, then: (Boolean) -> Unit) {
        if (usb.hasPermission(device)) return then(true)
        val action = "$packageName.USB_PERMISSION"
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                unregisterReceiver(this)
                then(i.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false))
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(receiver, IntentFilter(action))
        }
        // Mutable so the system can add the grant; explicit (setPackage), as Android 14 requires.
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        usb.requestPermission(device, PendingIntent.getBroadcast(this, 0, Intent(action).setPackage(packageName), flags))
    }

    private fun write(device: UsbDevice, bytes: ByteArray) {
        val (intf, out) = port(device) ?: throw IOException("Not a USB printer")
        val conn = usb.openDevice(device) ?: throw IOException("Could not open the USB printer")
        try {
            if (!conn.claimInterface(intf, true)) throw IOException("The USB printer is busy")
            // 16 KB pieces: Android before 9 truncates larger bulk transfers.
            var off = 0
            while (off < bytes.size) {
                val n = conn.bulkTransfer(out, bytes, off, minOf(16384, bytes.size - off), 5000)
                if (n <= 0) throw IOException("The USB printer took $off of ${bytes.size} bytes")
                off += n
            }
            conn.releaseInterface(intf)
        } finally {
            conn.close()
        }
    }
}
