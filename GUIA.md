# Checador de asistencia – Mezcal Amarás

App Android (APK) para que cada empleado registre su asistencia con **foto + ubicación** desde su propio celular.
Los registros llegan a una hoja de Google Sheets (cuenta de TI) y las fotos a una carpeta de Google Drive.

```
Celular (APK) ──► Google Apps Script ──► Hoja "Checador Asistencia" (Sitios, Usuarios, Registros, Reporte diario)
                                    └──► Carpeta "Fotos asistencia" / aaaa-mm-dd / foto.jpg
```

## Carpetas

| Carpeta | Qué es |
|---|---|
| `backend\Codigo.gs` | Código del servidor (se pega en Apps Script). |
| `backend\appsscript.json` | Manifiesto (zona horaria Ciudad de México). Opcional. |
| `app\` | Código de la app Flutter. El APK sale en `app\build\app\outputs\flutter-apk\app-release.apk`. |
| `app\android\key.properties` + `app\android\app\checador-amaras.jks` | **Llave de firma del APK. Respáldala** (sin ella no se pueden instalar actualizaciones encima). No la compartas. |

---

## 1. Hoja de cálculo y servidor (una sola vez, con la cuenta de TI)

1. En Google Drive (cuenta de TI; de preferencia en una **unidad compartida** de la empresa) crea una hoja de cálculo nueva llamada **Checador Asistencia**.
2. Menú **Extensiones → Apps Script**. Borra lo que trae y pega todo el contenido de `backend\Codigo.gs`. Guarda (ícono de disco). Nombre del proyecto: *Checador Amarás*.
3. (Opcional) En Apps Script: ⚙ Configuración del proyecto → marca "Mostrar el archivo de manifiesto appsscript.json" → reemplaza su contenido por `backend\appsscript.json`.
4. Regresa a la hoja y recárgala. Aparece el menú **Checador**. Elige **Checador → Configurar (primera vez)**. Google pedirá autorizar el script (es tu propio script: *Revisar permisos → tu cuenta → Avanzado → Ir a Checador Amarás → Permitir*).
   - Crea las pestañas **Sitios, Usuarios, Registros, Reporte diario**, la carpeta **Fotos asistencia** y el reporte automático de las 23:45.
5. **Publicar** (en Apps Script): **Implementar → Nueva implementación → tipo "Aplicación web"**
   - Ejecutar como: **Yo (cuenta de TI)**
   - Quién tiene acceso: **Cualquier usuario** (la app no usa cuentas de Google; la seguridad es el usuario/contraseña de la hoja)
   - Copia la **URL de la aplicación web** (termina en `/exec`) y pásala para compilar la app.

> Si después cambias el código: **Implementar → Administrar implementaciones → ✏ → Versión: Nueva versión → Implementar**. Así la URL no cambia.

## 2. Dar de alta sitios y empleados

**Pestaña Sitios** – una fila por lugar de trabajo:

| Sitio | Latitud | Longitud | Radio (m) |
|---|---|---|---|
| Tlacolula | 16.954321 | -96.475432 | 150 |

Para obtener las coordenadas: en Google Maps, clic derecho sobre el lugar → clic en las coordenadas (se copian) → pégalas en Latitud y Longitud.
El radio es la distancia para considerar que la persona "está en el sitio". **Fuera del radio el registro se acepta igual**, pero queda marcado "Dentro del sitio = No".

**Pestaña Usuarios** – una fila por empleado:

| Usuario | Nombre | Sitio | Activo | Contraseña nueva |
|---|---|---|---|---|
| jperez | Juan Pérez López | Tlacolula | Sí | 4821 |

- **Usuario**: sin espacios ni acentos (minúsculas). Es lo que escribe en la app.
- **Contraseña nueva**: al escribirla se **cifra sola y la celda se borra** (queda la fecha en "Contraseña asignada"). Mínimo 4 caracteres. Si no se borró, usa **Checador → Aplicar contraseñas nuevas**.
- Para **cambiar** una contraseña: escribe otra en "Contraseña nueva". El empleado tendrá que volver a entrar en la app.
- Para **dar de baja**: Activo = **No** (no borres la fila, para conservar su historial).
- Las columnas Hash, Salt y Token están ocultas: no las modifiques.

## 3. Uso de la app (empleado)

1. Instala el APK (ver punto 5) y entra con usuario y contraseña (la primera vez necesita internet).
2. La pantalla muestra el botón que toca según la hora del día:
   **Entrada → (Salida a comer → Regreso de comer, opcionales) → Salida**. "Otro tipo de registro" permite elegir cualquiera.
3. Al tocar el botón: se toma la **foto** (cámara frontal), se obtiene la **ubicación GPS** y se muestra la confirmación (indica si está dentro o fuera de su sitio).
4. **Sin señal**: el registro se guarda en el teléfono con la hora real de la foto y se envía solo al recuperar señal (con la app abierta, al volver a abrirla o deslizando hacia abajo para actualizar). En la hoja queda "Enviado sin señal = Sí".
   - No se puede cerrar sesión con registros pendientes.

## 4. Reporte diario

- **Registros**: una fila por checada con fecha, hora, empleado, tipo, dentro del sitio, distancia, liga **Ver mapa** y liga **Ver foto**, y observaciones (GPS simulado, hora del teléfono alterada, fuera del sitio).
- **Reporte diario**: una fila por empleado activo y día: entrada, salida a comer, regreso, salida, **horas trabajadas** (descontando comida), minutos de comida, checadas fuera del sitio y observaciones (falta, sin salida, etc.).
  - Se genera solo cada noche a las 23:45. También: **Checador → Generar reporte de hoy** o **… de una fecha**.
  - Si un registro llegó tarde (sin señal), vuelve a generar el reporte de esa fecha.

## 5. Compilar e instalar el APK (TI)

Requisitos en la PC (ya instalados): Flutter en `C:\src\flutter`, Android Studio, Git.
La primera vez: abrir **Android Studio** → asistente *Standard* → aceptar las licencias del SDK → *Finish* (descarga el SDK de Android, ~3 GB).

Compilar (PowerShell):

```powershell
cd "$env:USERPROFILE\Desktop\Claude\Checador Asistencia\app"
C:\src\flutter\bin\flutter.bat build apk --release --dart-define=API_URL=https://script.google.com/macros/s/XXXX/exec
```

Instalar en cada celular: enviar `app-release.apk` (WhatsApp/Drive/cable) → abrirlo → permitir "instalar apps de origen desconocido" → Instalar.
Para actualizar: subir `version:` en `app\pubspec.yaml` (p. ej. `1.0.1+2`), compilar con la **misma llave** e instalar encima.

## Límites a tener en cuenta

- Apps Script atiende ~30 peticiones a la vez; si muchos checan en el mismo minuto, algunos registros se reintentan solos segundos después.
- Las fotos (~100 KB c/u) usan el espacio de Drive de la cuenta de TI: ~50 empleados × 2–4 fotos/día ≈ 0.5–1 GB al año.
- La app envía pendientes cuando está abierta (no en segundo plano con la app cerrada).
- Turnos que cruzan la medianoche aparecen en dos días distintos del reporte.
