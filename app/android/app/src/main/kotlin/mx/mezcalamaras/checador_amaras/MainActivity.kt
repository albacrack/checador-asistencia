package mx.mezcalamaras.checador_amaras

import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Reloj interno del teléfono: milisegundos desde que se encendió.
        // El usuario no lo puede cambiar (a diferencia de la hora del sistema),
        // así el servidor verifica la hora real de las checadas hechas sin señal.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "checador/reloj")
            .setMethodCallHandler { call, result ->
                if (call.method == "leer") {
                    val arranques = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, -1)
                    } else {
                        -1
                    }
                    result.success(
                        mapOf(
                            "transcurrido" to SystemClock.elapsedRealtime(),
                            "arranques" to arranques,
                        )
                    )
                } else {
                    result.notImplemented()
                }
            }
    }
}
