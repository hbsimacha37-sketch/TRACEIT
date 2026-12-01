package com.traceit.app

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.Manifest
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.TotalCaptureResult
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Base64
import androidx.core.content.ContextCompat
import android.telephony.TelephonyManager
import android.telephony.SubscriptionManager
import android.content.pm.PackageManager


class MainActivity : FlutterActivity() {
    private val CHANNEL = "traceit/admin"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        BackgroundCameraPlugin.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestAdmin" -> {
                        val intent = Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                        intent.putExtra(
                            DevicePolicyManager.EXTRA_DEVICE_ADMIN,
                            ComponentName(this, TraceAdminReceiver::class.java)
                        )
                        intent.putExtra(
                            DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                            "TRACE IT needs admin access to prevent unauthorized uninstall."
                        )
                        startActivity(intent)
                        result.success(true)
                    }
                    "isAdmin" -> {
                        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
                        val comp = ComponentName(this, TraceAdminReceiver::class.java)
                        result.success(dpm.isAdminActive(comp))
                    }
                    "lockNow" -> {
                        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
                        val comp = ComponentName(this, TraceAdminReceiver::class.java)
                        if (dpm.isAdminActive(comp)) {
                            dpm.lockNow()
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                    "wipeData" -> {
                        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
                        val comp = ComponentName(this, TraceAdminReceiver::class.java)
                        if (dpm.isAdminActive(comp)) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                dpm.wipeData(0)
                            }
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                    "ring" -> {
                        try {
                            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            val max = audio.getStreamMaxVolume(AudioManager.STREAM_ALARM)
                            audio.setStreamVolume(AudioManager.STREAM_ALARM, max, 0)
                            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                            val player = MediaPlayer()
                            player.setDataSource(applicationContext, uri)
                            player.setAudioAttributes(
                                AudioAttributes.Builder()
                                    .setUsage(AudioAttributes.USAGE_ALARM)
                                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                    .build()
                            )
                            player.isLooping = true
                            player.prepare()
                            player.start()
                            // Auto-stop after 2 minutes
                            android.os.Handler(mainLooper).postDelayed({
                                try { player.stop(); player.release() } catch (_: Exception) {}
                            }, 120_000)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "capturePhoto" -> {
                        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
                                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            result.success("permission_denied")
                            return@setMethodCallHandler
                        }
                        val cameraManager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
                        val cameraIds = cameraManager.cameraIdList
                        if (cameraIds.isEmpty()) {
                            result.success("error")
                            return@setMethodCallHandler
                        }
                        val cameraId = cameraIds.firstOrNull { id ->
                            cameraManager.getCameraCharacteristics(id)
                                .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
                        } ?: cameraIds[0]

                        val cameraThread = HandlerThread("CameraCapture")
                        cameraThread.start()
                        val cameraHandler = Handler(cameraThread.looper)

                        val imageReader = ImageReader.newInstance(640, 480, ImageFormat.JPEG, 1)
                        var resultSent = false

                        fun cleanup(session: CameraCaptureSession?, camera: CameraDevice) {
                            try { session?.close() } catch (_: Exception) {}
                            try { camera.close() } catch (_: Exception) {}
                            try { imageReader.close() } catch (_: Exception) {}
                            cameraThread.quitSafely()
                        }

                        imageReader.setOnImageAvailableListener({ reader ->
                            if (resultSent) return@setOnImageAvailableListener
                            resultSent = true
                            val image = reader.acquireLatestImage()
                            try {
                                val buffer = image.planes[0].buffer
                                val bytes = ByteArray(buffer.remaining())
                                buffer.get(bytes)
                                val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
                                runOnUiThread { result.success(b64) }
                            } catch (e: Exception) {
                                runOnUiThread { result.success("error") }
                            } finally {
                                image?.close()
                            }
                        }, cameraHandler)

                        cameraManager.openCamera(cameraId, object : CameraDevice.StateCallback() {
                            override fun onOpened(camera: CameraDevice) {
                                try {
                                    camera.createCaptureSession(
                                        listOf(imageReader.surface),
                                        object : CameraCaptureSession.StateCallback() {
                                            override fun onConfigured(session: CameraCaptureSession) {
                                                try {
                                                    val captureRequest = camera.createCaptureRequest(
                                                        CameraDevice.TEMPLATE_STILL_CAPTURE
                                                    ).apply {
                                                        addTarget(imageReader.surface)
                                                        set(CaptureRequest.CONTROL_AF_MODE,
                                                            CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                                                    }.build()
                                                    session.capture(captureRequest,
                                                        object : CameraCaptureSession.CaptureCallback() {
                                                            override fun onCaptureCompleted(
                                                                s: CameraCaptureSession,
                                                                req: CaptureRequest,
                                                                res: TotalCaptureResult
                                                            ) {
                                                                Handler(mainLooper).postDelayed({
                                                                    cleanup(session, camera)
                                                                }, 500)
                                                            }
                                                        }, cameraHandler)
                                                    // 10-second timeout: unblock the channel future if the
                                                    // image listener never fires (hardware stall / session loss).
                                                    Handler(mainLooper).postDelayed({
                                                        if (!resultSent) {
                                                            resultSent = true
                                                            cleanup(session, camera)
                                                            result.success("error")
                                                        }
                                                    }, 10_000)
                                                } catch (e: Exception) {
                                                    cleanup(session, camera)
                                                    if (!resultSent) { resultSent = true; runOnUiThread { result.success("error") } }
                                                }
                                            }
                                            override fun onConfigureFailed(session: CameraCaptureSession) {
                                                cleanup(session, camera)
                                                if (!resultSent) { resultSent = true; runOnUiThread { result.success("error") } }
                                            }
                                        }, cameraHandler)
                                } catch (e: Exception) {
                                    try { camera.close() } catch (_: Exception) {}
                                    try { imageReader.close() } catch (_: Exception) {}
                                    cameraThread.quitSafely()
                                    if (!resultSent) { resultSent = true; runOnUiThread { result.success("error") } }
                                }
                            }
                            override fun onDisconnected(camera: CameraDevice) {
                                cleanup(null, camera)
                                if (!resultSent) { resultSent = true; runOnUiThread { result.success("error") } }
                            }
                            override fun onError(camera: CameraDevice, error: Int) {
                                cleanup(null, camera)
                                if (!resultSent) { resultSent = true; runOnUiThread { result.success("error") } }
                            }
                        }, cameraHandler)
                    }
                    "getSimInfo" -> {
                        try {
                            val tm = getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
                            val hasPermission = ContextCompat.checkSelfPermission(
                                this, Manifest.permission.READ_PHONE_STATE
                            ) == PackageManager.PERMISSION_GRANTED

                            if (!hasPermission) {
                                result.success(mapOf("iccid" to null, "phoneNumber" to null))
                                return@setMethodCallHandler
                            }

                            // Slot 0 (primary SIM)
                            var iccid: String? = null
                            var phoneNumber: String? = null
                            try {
                                iccid = tm.simSerialNumber?.takeIf { it.isNotEmpty() }
                                phoneNumber = tm.line1Number?.takeIf { it.isNotEmpty() }
                            } catch (_: SecurityException) {}

                            // Dual-SIM: check slot 1 if available (API 22+)
                            var iccid2: String? = null
                            var phoneNumber2: String? = null
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
                                try {
                                    val sm = getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as SubscriptionManager
                                    val subs = sm.activeSubscriptionInfoList
                                    if (subs != null && subs.size > 1) {
                                        val sub1 = subs[1]
                                        val tm2 = tm.createForSubscriptionId(sub1.subscriptionId)
                                        iccid2 = tm2.simSerialNumber?.takeIf { it.isNotEmpty() }
                                        phoneNumber2 = tm2.line1Number?.takeIf { it.isNotEmpty() }
                                    }
                                } catch (_: Exception) {}
                            }

                            result.success(mapOf(
                                "iccid" to iccid,
                                "phoneNumber" to phoneNumber,
                                "iccid2" to iccid2,
                                "phoneNumber2" to phoneNumber2
                            ))
                        } catch (e: Exception) {
                            result.success(mapOf("iccid" to null, "phoneNumber" to null))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
