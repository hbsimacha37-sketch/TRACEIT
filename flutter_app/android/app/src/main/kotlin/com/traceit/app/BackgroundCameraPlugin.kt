package com.traceit.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.*
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Base64
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object BackgroundCameraPlugin {
    fun register(messenger: BinaryMessenger, context: Context) {
        MethodChannel(messenger, "traceit/camera").setMethodCallHandler { call, result ->
            if (call.method == "capturePhoto") {
                capturePhoto(context, result)
            } else {
                result.notImplemented()
            }
        }
    }

    private fun capturePhoto(context: Context, result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA)
                != PackageManager.PERMISSION_GRANTED) {
            result.success("permission_denied")
            return
        }
        val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val ids = cameraManager.cameraIdList
        if (ids.isEmpty()) { result.success("error"); return }
        val cameraId = ids.firstOrNull { id ->
            cameraManager.getCameraCharacteristics(id)
                .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
        } ?: ids[0]

        val thread = HandlerThread("BgCameraCapture")
        thread.start()
        val handler = Handler(thread.looper)
        val imageReader = ImageReader.newInstance(640, 480, ImageFormat.JPEG, 1)
        var sent = false

        fun finish(session: CameraCaptureSession?, camera: CameraDevice) {
            try { session?.close() } catch (_: Exception) {}
            try { camera.close() } catch (_: Exception) {}
            try { imageReader.close() } catch (_: Exception) {}
            thread.quitSafely()
        }

        handler.postDelayed({
            if (!sent) { sent = true; result.success("error") }
        }, 10_000)

        imageReader.setOnImageAvailableListener({ reader ->
            if (sent) return@setOnImageAvailableListener
            sent = true
            val image = reader.acquireLatestImage()
            try {
                val buf = image.planes[0].buffer
                val bytes = ByteArray(buf.remaining())
                buf.get(bytes)
                result.success(Base64.encodeToString(bytes, Base64.NO_WRAP))
            } catch (e: Exception) {
                result.success("error")
            } finally {
                image?.close()
            }
        }, handler)

        cameraManager.openCamera(cameraId, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                try {
                    camera.createCaptureSession(listOf(imageReader.surface),
                        object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                try {
                                    val req = camera.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                                        addTarget(imageReader.surface)
                                        set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                                    }.build()
                                    session.capture(req, object : CameraCaptureSession.CaptureCallback() {
                                        override fun onCaptureCompleted(s: CameraCaptureSession, r: CaptureRequest, res: TotalCaptureResult) {
                                            handler.postDelayed({ finish(session, camera) }, 500)
                                        }
                                    }, handler)
                                } catch (e: Exception) {
                                    finish(session, camera)
                                    if (!sent) { sent = true; result.success("error") }
                                }
                            }
                            override fun onConfigureFailed(session: CameraCaptureSession) {
                                finish(session, camera)
                                if (!sent) { sent = true; result.success("error") }
                            }
                        }, handler)
                } catch (e: Exception) {
                    try { camera.close() } catch (_: Exception) {}
                    try { imageReader.close() } catch (_: Exception) {}
                    thread.quitSafely()
                    if (!sent) { sent = true; result.success("error") }
                }
            }
            override fun onDisconnected(camera: CameraDevice) { finish(null, camera); if (!sent) { sent = true; result.success("error") } }
            override fun onError(camera: CameraDevice, error: Int) { finish(null, camera); if (!sent) { sent = true; result.success("error") } }
        }, handler)
    }
}
