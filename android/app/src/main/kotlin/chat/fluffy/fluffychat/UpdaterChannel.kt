package chat.fluffy.fluffychat

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

object UpdaterChannel {
    fun register(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            "io.github.basilelt.hairychat/updater"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstallPackages" ->
                    result.success(
                        Build.VERSION.SDK_INT < 26 || app.packageManager.canRequestPackageInstalls()
                    )

                "openInstallPermissionSettings" -> {
                    val intent = if (Build.VERSION.SDK_INT >= 26) {
                        Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${app.packageName}")
                        )
                    } else {
                        Intent(Settings.ACTION_SECURITY_SETTINGS)
                    }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    app.startActivity(intent)
                    result.success(null)
                }

                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("bad_args", "path missing", null)
                    } else {
                        val uri = FileProvider.getUriForFile(
                            app, "${app.packageName}.updater", File(path)
                        )
                        val intent = Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_ACTIVITY_NEW_TASK
                            )
                        app.startActivity(intent)
                        result.success(null)
                    }
                }

                "installerPackage" -> {
                    val installer = if (Build.VERSION.SDK_INT >= 30) {
                        app.packageManager.getInstallSourceInfo(app.packageName)
                            .installingPackageName
                    } else {
                        @Suppress("DEPRECATION")
                        app.packageManager.getInstallerPackageName(app.packageName)
                    }
                    result.success(installer)
                }

                else -> result.notImplemented()
            }
        }
    }
}

class UpdaterFileProvider : FileProvider()
