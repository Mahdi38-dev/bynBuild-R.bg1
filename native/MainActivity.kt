package com.rbg.rbg

import android.os.Bundle
import android.widget.Toast
import com.google.android.gms.common.moduleinstall.InstallStatusListener
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate.InstallState.STATE_CANCELED
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate.InstallState.STATE_COMPLETED
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate.InstallState.STATE_FAILED
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private val listener = object : InstallStatusListener {
        override fun onInstallStatusUpdated(update: ModuleInstallStatusUpdate) {
            when (update.installState) {
                STATE_COMPLETED -> done("أداة إزالة الخلفية جاهزة ✅")
                STATE_FAILED, STATE_CANCELED -> done("فشل تنزيل النموذج (${update.errorCode})")
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val segmenter = SubjectSegmentation.getClient(
            SubjectSegmenterOptions.Builder().enableForegroundConfidenceMask().build()
        )
        val request = ModuleInstallRequest.newBuilder()
            .addApi(segmenter)
            .setListener(listener)
            .build()
        ModuleInstall.getClient(this).installModules(request)
            .addOnSuccessListener {
                if (!it.areModulesAlreadyInstalled()) show("جارٍ تنزيل نموذج إزالة الخلفية…")
            }
            .addOnFailureListener { show("تعذر تنزيل النموذج: ${it.message}") }
    }

    private fun done(text: String) {
        show(text)
        ModuleInstall.getClient(this).unregisterListener(listener)
    }

    private fun show(text: String) = Toast.makeText(this, text, Toast.LENGTH_LONG).show()
}
