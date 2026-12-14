/**
 * CHECADOR DE ASISTENCIA – MEZCAL AMARÁS
 * Backend en Google Apps Script, vinculado a la hoja de cálculo "Checador Asistencia".
 *
 * Hojas que usa (las crea el menú Checador > Configurar):
 *   Sitios          – ubicación registrada de cada sitio (lat, lng, radio en metros)
 *   Usuarios        – empleados, su sitio, contraseña (se guarda cifrada)
 *   Registros       – una fila por cada checada (con liga a foto y mapa)
 *   Reporte diario  – resumen por empleado y día (se genera cada noche)
 *
 * Las fotos se guardan en la carpeta "Fotos asistencia" (subcarpeta por día),
 * junto a esta hoja de cálculo en Drive.
 */

const TZ = 'America/Mexico_City';
const VERSION_BACKEND = '1.3';

const HOJA = {
  SITIOS: 'Sitios',
  USUARIOS: 'Usuarios',
  REGISTROS: 'Registros',
  REPORTE: 'Reporte diario',
  CONFIG: 'Configuración',
};

/** Parámetros de la hoja Configuración. */
const CONF = {
  VERSION_MINIMA: 'Versión mínima de la app',
  ENLACE: 'Enlace de descarga',
};

const TIPOS = {
  ENTRADA: 'Entrada',
  SALIDA_COMIDA: 'Salida a comer',
  REGRESO_COMIDA: 'Regreso de comer',
  SALIDA: 'Salida',
};

const COLS = {
  SITIOS: ['Sitio', 'Latitud', 'Longitud', 'Radio (m)'],
  USUARIOS: ['Usuario', 'Nombre', 'Sitio', 'Activo', 'Contraseña nueva', 'Contraseña asignada', 'Último acceso', 'Hash', 'Salt', 'Token',
    'Hora entrada', 'Hora salida', 'Días laborales'],
  REGISTROS: ['ID', 'Fecha', 'Hora', 'Usuario', 'Nombre', 'Tipo', 'Sitio asignado', 'Dentro del sitio',
    'Distancia al sitio (m)', 'Latitud', 'Longitud', 'Precisión GPS (m)', 'Ubicación simulada', 'Mapa', 'Foto',
    'Enviado sin señal', 'Hora de recepción', 'Observaciones', 'Dispositivo', 'Versión app', 'Prueba de vida'],
  REPORTE: ['Fecha', 'Usuario', 'Nombre', 'Sitio', 'Entrada', 'Salida a comer', 'Regreso de comer', 'Salida',
    'Horas trabajadas', 'Minutos de comida', 'Checadas fuera del sitio', 'Observaciones', 'Horario', 'Retardo (min)'],
};

const MAX_INTENTOS_LOGIN = 5;          // intentos fallidos antes de bloquear
const MINUTOS_BLOQUEO = 15;
const MIN_LARGO_CONTRASENA = 4;
const TOLERANCIA_RELOJ_MIN = 10;       // diferencia permitida entre hora del teléfono y del servidor
const TOLERANCIA_RETARDO_MIN = 10;     // minutos después de la hora de entrada antes de contar retardo
const FILAS_RECIENTES = 6000;          // filas de Registros que se revisan en cada checada (~1 mes)
const MESES_EN_REGISTROS = 2;          // meses que se quedan en Registros; lo anterior va al archivo histórico

/* ============================================================
 *  MENÚ Y CONFIGURACIÓN
 * ============================================================ */

function onOpen() {
  SpreadsheetApp.getUi().createMenu('Checador')
    .addItem('Configurar (primera vez)', 'configurar')
    .addSeparator()
    .addItem('Aplicar contraseñas nuevas', 'aplicarContrasenas')
    .addItem('Generar reporte de hoy', 'generarReporteHoy')
    .addItem('Generar reporte de una fecha…', 'generarReporteFecha')
    .addSeparator()
    .addItem('Archivar registros antiguos', 'archivarRegistros')
    .addToUi();
}

/** Cifra la contraseña en cuanto se escribe en la columna "Contraseña nueva". */
function onEdit(e) {
  try {
    const hoja = e.range.getSheet();
    if (hoja.getName() === HOJA.CONFIG) {   // que la app vea el cambio de inmediato
      CacheService.getScriptCache().remove('config_app');
      return;
    }
    if (hoja.getName() !== HOJA.USUARIOS || e.range.getRow() < 2) return;
    const col = COLS.USUARIOS.indexOf('Contraseña nueva') + 1;
    if (e.range.getColumn() <= col && col <= e.range.getLastColumn()) aplicarContrasenas(true);
  } catch (err) {
    // en un onEdit no mostramos errores
  }
}

function configurar() {
  const ss = SpreadsheetApp.getActive();
  ss.setSpreadsheetTimeZone(TZ);

  const sitios = asegurarHoja_(HOJA.SITIOS, COLS.SITIOS);
  if (sitios.getLastRow() < 2) {
    sitios.getRange(2, 1, 3, 4).setValues([
      ['Tlacolula', '', '', 150],
      ['Envasadora', '', '', 150],
      ['Oficina', '', '', 150],
    ]);
  }
  sitios.getRange('B:C').setNumberFormat('0.000000');

  const usuarios = asegurarHoja_(HOJA.USUARIOS, COLS.USUARIOS);
  const nU = COLS.USUARIOS.length;
  // columnas técnicas ocultas
  usuarios.hideColumns(COLS.USUARIOS.indexOf('Hash') + 1, 3);
  usuarios.getRange(1, COLS.USUARIOS.indexOf('Contraseña nueva') + 1)
    .setNote('Escribe aquí la contraseña del empleado. Se cifra automáticamente y la celda se borra.');
  usuarios.getRange('A:A').setNumberFormat('@');
  const reglaSitio = SpreadsheetApp.newDataValidation()
    .requireValueInRange(sitios.getRange('A2:A'), true).setAllowInvalid(false).build();
  usuarios.getRange(2, 3, 999, 1).setDataValidation(reglaSitio);
  const reglaActivo = SpreadsheetApp.newDataValidation().requireValueInList(['Sí', 'No'], true).build();
  usuarios.getRange(2, 4, 999, 1).setDataValidation(reglaActivo);
  usuarios.setColumnWidths(1, nU, 140);
  // Horario: hora de entrada/salida y días que trabaja
  const colEnt = COLS.USUARIOS.indexOf('Hora entrada') + 1;
  usuarios.getRange(2, colEnt, 999, 2).setNumberFormat('HH:mm');
  usuarios.getRange(1, colEnt).setNote('Hora a la que debe entrar, p. ej. 08:00. Con más de ' +
    TOLERANCIA_RETARDO_MIN + ' min de diferencia el reporte marca retardo. A esta hora le llega un aviso al celular.');
  usuarios.getRange(1, colEnt + 1).setNote('Hora de salida, p. ej. 17:00. A esta hora le llega un aviso al celular.');
  usuarios.getRange(1, colEnt + 2).setNote('Días que trabaja: L-V, L-S, L-D o una lista como L,M,X,J,V ' +
    '(L lunes, M martes, X miércoles, J jueves, V viernes, S sábado, D domingo). Vacío = todos los días.');
  const reglaDias = SpreadsheetApp.newDataValidation()
    .requireValueInList(['L-V', 'L-S', 'L-D'], true).setAllowInvalid(true).build();
  usuarios.getRange(2, colEnt + 2, 999, 1).setDataValidation(reglaDias);

  const registros = asegurarHoja_(HOJA.REGISTROS, COLS.REGISTROS);
  registros.getRange('A:C').setNumberFormat('@');   // ID, Fecha y Hora como texto
  registros.getRange('Q:Q').setNumberFormat('@');
  registros.hideColumns(1);

  const reporte = asegurarHoja_(HOJA.REPORTE, COLS.REPORTE);
  reporte.getRange('A:H').setNumberFormat('@');
  reporte.getRange('I:I').setNumberFormat('0.00');
  reporte.getRange('M:M').setNumberFormat('@');

  // Carpeta de fotos junto a la hoja
  carpetaFotos_();

  // Reporte automático cada noche (23:45)
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'reporteNocturno')
    .forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('reporteNocturno').timeBased().atHour(23).nearMinute(45).everyDays(1)
    .inTimezone(TZ).create();

  // Archivo histórico: el día 1 de cada mes a las 3:00
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'archivarRegistros')
    .forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('archivarRegistros').timeBased().onMonthDay(1).atHour(3).inTimezone(TZ).create();

  // Configuración de la app (aviso de versión nueva)
  const conf = asegurarHoja_(HOJA.CONFIG, ['Parámetro', 'Valor']);
  const existentes = conf.getRange('A:A').getDisplayValues().map(r => r[0]);
  [[CONF.VERSION_MINIMA, '', 'Si la app del empleado es más vieja que esta versión (p. ej. 1.2.0), le aparece un aviso para actualizar.'],
   [CONF.ENLACE, '', 'Enlace donde los empleados descargan el APK nuevo (p. ej. un archivo compartido en Drive).']]
    .forEach(([p, v, nota]) => {
      if (existentes.indexOf(p) < 0) {
        conf.appendRow([p, v]);
        conf.getRange(conf.getLastRow(), 1).setNote(nota);
      }
    });
  conf.getRange('B:B').setNumberFormat('@');
  conf.setColumnWidth(1, 220);
  conf.setColumnWidth(2, 420);

  const hojaVacia = ss.getSheetByName('Hoja 1') || ss.getSheetByName('Sheet1') || ss.getSheetByName('Hoja1');
  if (hojaVacia && ss.getSheets().length > 1) ss.deleteSheet(hojaVacia);

  SpreadsheetApp.getUi().alert(
    'Checador configurado',
    '1) Llena en "Sitios" la latitud y longitud de cada sitio (clic derecho en Google Maps → copiar coordenadas).\n' +
    '2) Da de alta a los empleados en "Usuarios" (Usuario, Nombre, Sitio, Activo = Sí y su contraseña).\n' +
    '3) Publica el script: Implementar → Nueva implementación → Aplicación web.',
    SpreadsheetApp.getUi().ButtonSet.OK);
}

function asegurarHoja_(nombre, columnas) {
  const ss = SpreadsheetApp.getActive();
  let hoja = ss.getSheetByName(nombre);
  if (!hoja) hoja = ss.insertSheet(nombre);
  hoja.getRange(1, 1, 1, columnas.length).setValues([columnas])
    .setFontWeight('bold').setBackground('#704C1C').setFontColor('#F3E9D2');
  hoja.setFrozenRows(1);
  return hoja;
}

function carpetaFotos_() {
  const props = PropertiesService.getScriptProperties();
  const id = props.getProperty('CARPETA_FOTOS');
  if (id) {
    try { return DriveApp.getFolderById(id); } catch (e) { /* se borró: la recreamos */ }
  }
  const archivo = DriveApp.getFileById(SpreadsheetApp.getActive().getId());
  const padres = archivo.getParents();
  const padre = padres.hasNext() ? padres.next() : DriveApp.getRootFolder();
  const existentes = padre.getFoldersByName('Fotos asistencia');
  const carpeta = existentes.hasNext() ? existentes.next() : padre.createFolder('Fotos asistencia');
  props.setProperty('CARPETA_FOTOS', carpeta.getId());
  return carpeta;
}

/** Subcarpeta del día (yyyy-MM-dd). Se llama dentro de un candado para no duplicarla. */
function carpetaDelDia_(fecha) {
  const cache = CacheService.getScriptCache();
  const clave = 'carpeta_' + fecha;
  const id = cache.get(clave);
  if (id) {
    try { return DriveApp.getFolderById(id); } catch (e) { /* continuar */ }
  }
  const raiz = carpetaFotos_();
  const it = raiz.getFoldersByName(fecha);
  const carpeta = it.hasNext() ? it.next() : raiz.createFolder(fecha);
  cache.put(clave, carpeta.getId(), 21600);
  return carpeta;
}

/* ============================================================
 *  CONTRASEÑAS
 * ============================================================ */

function aplicarContrasenas(silencioso) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.USUARIOS);
  const datos = hoja.getDataRange().getValues();
  const c = indices_(COLS.USUARIOS);
  let aplicadas = 0, cortas = 0;
  for (let i = 1; i < datos.length; i++) {
    const nueva = String(datos[i][c['Contraseña nueva']] || '').trim();
    if (!nueva) continue;
    const fila = i + 1;
    if (nueva.length < MIN_LARGO_CONTRASENA) {
      hoja.getRange(fila, c['Contraseña nueva'] + 1).setValue('')
        .setNote('Mínimo ' + MIN_LARGO_CONTRASENA + ' caracteres. Escríbela de nuevo.');
      cortas++;
      continue;
    }
    const salt = Utilities.getUuid();
    hoja.getRange(fila, c['Hash'] + 1, 1, 3).setValues([[hash_(salt, nueva), salt, '']]); // borra token: obliga a volver a entrar
    hoja.getRange(fila, c['Contraseña nueva'] + 1).setValue('').clearNote();
    hoja.getRange(fila, c['Contraseña asignada'] + 1)
      .setValue(Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd HH:mm'));
    aplicadas++;
  }
  if (!silencioso) {
    SpreadsheetApp.getActive().toast(
      aplicadas + ' contraseña(s) aplicada(s)' + (cortas ? '; ' + cortas + ' muy corta(s)' : ''), 'Checador');
  }
}

function hash_(salt, texto) {
  const bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, salt + '|' + texto, Utilities.Charset.UTF_8);
  return bytes.map(b => ('0' + (b & 0xff).toString(16)).slice(-2)).join('');
}

/* ============================================================
 *  API WEB (la llama la app)
 * ============================================================ */

function doGet() {
  return json_({ ok: true, servicio: 'checador-amaras', version: VERSION_BACKEND });
}

function doPost(e) {
  try {
    const req = JSON.parse(e.postData.contents);
    switch (req.accion) {
      case 'login': return json_(login_(req));
      case 'registro': return json_(registro_(req));
      case 'estado': return json_(estado_(req));
      default: return json_({ ok: false, error: 'Acción no válida' });
    }
  } catch (err) {
    return json_({ ok: false, error: 'Error del servidor: ' + err.message });
  }
}

function json_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

function login_(req) {
  const usuario = normalizarUsuario_(req.usuario);
  const password = String(req.password || '');
  if (!usuario || !password) return { ok: false, error: 'Escribe usuario y contraseña' };

  const cache = CacheService.getScriptCache();
  const claveFallos = 'fallos_' + usuario;
  const fallos = Number(cache.get(claveFallos) || 0);
  if (fallos >= MAX_INTENTOS_LOGIN) {
    return { ok: false, error: 'Demasiados intentos. Espera ' + MINUTOS_BLOQUEO + ' minutos.' };
  }

  const u = buscarUsuario_(usuario);
  if (!u || !u.hash || hash_(u.salt, password) !== u.hash) {
    cache.put(claveFallos, String(fallos + 1), MINUTOS_BLOQUEO * 60);
    return { ok: false, error: 'Usuario o contraseña incorrectos' };
  }
  if (!u.activo) return { ok: false, error: 'Usuario inactivo. Consulta con Recursos Humanos.' };
  cache.remove(claveFallos);

  let token = u.token;
  if (!token) {
    token = Utilities.getUuid() + Utilities.getUuid().replace(/-/g, '');
    u.hoja.getRange(u.fila, u.c['Token'] + 1).setValue(token);
  }
  u.hoja.getRange(u.fila, u.c['Último acceso'] + 1)
    .setValue(Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd HH:mm'));

  return { ok: true, token: token, usuario: usuario, nombre: u.nombre, sitio: sitio_(u.sitio), horario: u.horario,
    app: configApp_() };
}

/** Versión mínima y enlace de descarga (hoja Configuración). Se guarda 10 min en caché. */
function configApp_() {
  const cache = CacheService.getScriptCache();
  const guardado = cache.get('config_app');
  if (guardado) return JSON.parse(guardado);
  const res = { versionMinima: '', enlace: '' };
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.CONFIG);
  if (hoja) {
    hoja.getDataRange().getDisplayValues().forEach(r => {
      const p = String(r[0]).trim(), v = String(r[1] || '').trim();
      if (p === CONF.VERSION_MINIMA) res.versionMinima = v;
      if (p === CONF.ENLACE) res.enlace = v;
    });
  }
  cache.put('config_app', JSON.stringify(res), 600);
  return res;
}

function estado_(req) {
  const u = autenticar_(req);
  if (u.error) return { ok: false, error: u.error, sesionInvalida: true };
  const hoy = Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd');
  return { ok: true, nombre: u.nombre, sitio: sitio_(u.sitio), horario: u.horario, app: configApp_(), hoy: hoy,
    registros: registrosDe_(u.usuario, hoy) };
}

function registro_(req) {
  const u = autenticar_(req);
  if (u.error) return { ok: false, error: u.error, sesionInvalida: true };

  const tipo = TIPOS[req.tipo];
  if (!tipo) return { ok: false, error: 'Tipo de registro no válido' };
  const id = String(req.id || '');
  if (!/^[0-9a-f-]{36}$/i.test(id)) return { ok: false, error: 'ID no válido' };
  if (!req.foto) return { ok: false, error: 'Falta la foto' };

  const ahora = new Date();
  const offline = req.offline === true;
  const obs = [];

  // Hora de la checada. La hora del teléfono se puede alterar (sobre todo sin señal),
  // así que se verifica con el reloj interno del teléfono, que no se puede cambiar:
  // hora real = hora del servidor − (reloj al enviar − reloj al tomar la foto).
  let capturado = req.capturadoEn ? new Date(Number(req.capturadoEn)) : ahora;
  const v = horaVerificada_(req, ahora);
  if (v.estado === 'ok') {
    if (Math.abs(capturado - v.hora) > TOLERANCIA_RELOJ_MIN * 60000) {
      obs.push('Hora del teléfono alterada: decía ' + Utilities.formatDate(capturado, TZ, 'yyyy-MM-dd HH:mm') +
        '; se registró la hora real');
      capturado = v.hora;
    }
  } else if (v.estado === 'reinicio') {
    if (offline || Math.abs(ahora - capturado) > TOLERANCIA_RELOJ_MIN * 60000) {
      obs.push('Hora no verificable: el teléfono se reinició antes de enviar');
    }
  } else if (!offline && Math.abs(ahora - capturado) > TOLERANCIA_RELOJ_MIN * 60000) {
    // versión anterior de la app (sin reloj interno)
    obs.push('La hora del teléfono no coincide con la del servidor');
  }
  if (capturado > ahora) capturado = ahora;   // nunca una checada "en el futuro"
  const fecha = Utilities.formatDate(capturado, TZ, 'yyyy-MM-dd');
  const hora = Utilities.formatDate(capturado, TZ, 'HH:mm:ss');

  const lock = LockService.getScriptLock();

  // 1) ¿Ya se recibió? (reintentos de la app)  + carpeta del día
  let carpeta;
  lock.waitLock(25000);
  try {
    if (existeRegistro_(id)) return { ok: true, duplicado: true, id: id };
    carpeta = carpetaDelDia_(fecha);
  } finally {
    lock.releaseLock();
  }

  // 2) Guardar la foto (fuera del candado: es lo más lento)
  const nombreFoto = fecha + '_' + hora.replace(/:/g, '') + '_' + u.usuario + '_' + tipo.replace(/ /g, '-') + '.jpg';
  const blob = Utilities.newBlob(Utilities.base64Decode(req.foto), 'image/jpeg', nombreFoto);
  const archivo = carpeta.createFile(blob);

  // 3) Ubicación vs sitio asignado
  const s = sitio_(u.sitio);
  const lat = numero_(req.lat), lng = numero_(req.lng);
  let distancia = '', dentro = 'Sin ubicación';
  if (lat !== null && lng !== null) {
    if (s.lat !== null && s.lng !== null) {
      distancia = Math.round(distanciaMetros_(lat, lng, s.lat, s.lng));
      dentro = distancia <= s.radio ? 'Sí' : 'No';
    } else {
      dentro = 'Sitio sin coordenadas';
    }
  }

  if (req.simulada === true) obs.push('Posible ubicación falsa (GPS simulado)');

  // Prueba de vida (app 1.3.0 o más nueva): parpadear / girar / sonreír antes de la foto
  const vida = { ok: 'Superada', fallida: 'No superada', no_disponible: 'No disponible' }[String(req.vida || '')] || '';
  if (vida === 'No superada') obs.push('Foto sin prueba de vida (no completó los retos)');
  if (vida === 'No disponible') obs.push('Prueba de vida no disponible en este teléfono');
  if (dentro === 'No') obs.push('Fuera del sitio asignado');

  const fila = [
    id, fecha, hora, u.usuario, u.nombre, tipo, u.sitio, dentro, distancia,
    lat === null ? '' : lat, lng === null ? '' : lng, numero_(req.precision) === null ? '' : Math.round(req.precision),
    req.simulada === true ? 'Sí' : 'No',
    '', '',   // Mapa y Foto: se ponen como fórmula después de agregar la fila
    offline ? 'Sí' : 'No',
    Utilities.formatDate(ahora, TZ, 'yyyy-MM-dd HH:mm:ss'),
    obs.join('; '),
    String(req.dispositivo || '').slice(0, 80),
    String(req.version || '').slice(0, 20),
    vida,
  ];

  // 4) Escribir la fila (con candado, revisando de nuevo duplicados)
  lock.waitLock(25000);
  try {
    if (existeRegistro_(id)) {
      archivo.setTrashed(true);
      return { ok: true, duplicado: true, id: id };
    }
    const hojaReg = SpreadsheetApp.getActive().getSheetByName(HOJA.REGISTROS);
    hojaReg.appendRow(fila);
    const n = hojaReg.getLastRow();
    const cR = indices_(COLS.REGISTROS);
    if (lat !== null) {
      hojaReg.getRange(n, cR['Mapa'] + 1)
        .setFormula('=HYPERLINK("https://www.google.com/maps?q=' + lat + ',' + lng + '","Ver mapa")');
    }
    hojaReg.getRange(n, cR['Foto'] + 1).setFormula('=HYPERLINK("' + archivo.getUrl() + '","Ver foto")');
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }

  return { ok: true, id: id, fecha: fecha, hora: hora, tipo: tipo, dentro: dentro, distancia: distancia };
}

/* ============================================================
 *  AUXILIARES DE DATOS
 * ============================================================ */

function indices_(columnas) {
  const m = {};
  columnas.forEach((n, i) => m[n] = i);
  return m;
}

function normalizarUsuario_(u) {
  return String(u || '').trim().toLowerCase();
}

function numero_(v) {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  return isFinite(n) ? n : null;
}

function buscarUsuario_(usuario) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.USUARIOS);
  const rango = hoja.getDataRange();
  const datos = rango.getValues();
  const c = indices_(COLS.USUARIOS);
  for (let i = 1; i < datos.length; i++) {
    if (normalizarUsuario_(datos[i][c['Usuario']]) === usuario) {
      const r = datos[i];
      // las horas se leen como texto (getValues da fechas de 1899 con zona horaria engañosa)
      const disp = hoja.getRange(i + 1, 1, 1, rango.getNumColumns()).getDisplayValues()[0];
      return {
        horario: horarioDe_(disp[c['Hora entrada']], disp[c['Hora salida']], disp[c['Días laborales']]),
        hoja: hoja, fila: i + 1, c: c, usuario: usuario,
        nombre: String(r[c['Nombre']] || usuario),
        sitio: String(r[c['Sitio']] || ''),
        activo: String(r[c['Activo']] || '').toLowerCase().startsWith('s'),
        hash: String(r[c['Hash']] || ''), salt: String(r[c['Salt']] || ''), token: String(r[c['Token']] || ''),
      };
    }
  }
  return null;
}

function autenticar_(req) {
  const usuario = normalizarUsuario_(req.usuario);
  const u = usuario ? buscarUsuario_(usuario) : null;
  if (!u || !u.token || String(req.token || '') !== u.token) {
    return { error: 'Tu sesión ya no es válida. Vuelve a iniciar sesión.' };
  }
  if (!u.activo) return { error: 'Usuario inactivo. Consulta con Recursos Humanos.' };
  return u;
}

function sitio_(nombre) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.SITIOS);
  const datos = hoja.getDataRange().getValues();
  for (let i = 1; i < datos.length; i++) {
    if (String(datos[i][0]).trim().toLowerCase() === String(nombre).trim().toLowerCase()) {
      return {
        nombre: String(datos[i][0]),
        lat: numero_(datos[i][1]), lng: numero_(datos[i][2]),
        radio: numero_(datos[i][3]) || 150,
      };
    }
  }
  return { nombre: nombre || 'Sin sitio', lat: null, lng: null, radio: 150 };
}

/** Rango con las últimas n filas de datos de una hoja (sin encabezado), o null si está vacía. */
function ultimasFilas_(hoja, n, columnas) {
  const ultima = hoja.getLastRow();
  if (ultima < 2) return null;
  const desde = Math.max(2, ultima - n + 1);
  return hoja.getRange(desde, 1, ultima - desde + 1, columnas);
}

/** ¿Ya se recibió esta checada? (reintentos de la app). Revisa solo las filas recientes. */
function existeRegistro_(id) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.REGISTROS);
  const rango = ultimasFilas_(hoja, FILAS_RECIENTES, 1);
  return rango !== null && rango.createTextFinder(id).matchEntireCell(true).findNext() !== null;
}

/** Checadas de un usuario en una fecha (hoy): están entre las filas más recientes. */
function registrosDe_(usuario, fecha) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.REGISTROS);
  const rango = ultimasFilas_(hoja, FILAS_RECIENTES, 8);
  if (!rango) return [];
  const datos = rango.getDisplayValues();
  const inv = {};
  Object.keys(TIPOS).forEach(k => inv[TIPOS[k]] = k);
  return datos
    .filter(r => r[1] === fecha && normalizarUsuario_(r[3]) === usuario)
    .map(r => ({ id: r[0], hora: r[2], tipo: inv[r[5]] || r[5], dentro: r[7] }));
}

function distanciaMetros_(lat1, lng1, lat2, lng2) {
  const R = 6371000, rad = Math.PI / 180;
  const dLat = (lat2 - lat1) * rad, dLng = (lng2 - lng1) * rad;
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(a));
}

/**
 * Hora real de la checada según el reloj interno del teléfono.
 * estado: 'ok' (hora calculada), 'reinicio' (el teléfono se reinició entre la foto y el envío)
 * o 'sin_datos' (versión anterior de la app).
 */
function horaVerificada_(req, ahora) {
  const rc = numero_(req.relojCaptura), re = numero_(req.relojEnvio);
  if (rc === null || re === null) return { estado: 'sin_datos' };
  const ac = numero_(req.arranquesCaptura), ae = numero_(req.arranquesEnvio);
  const mismoEncendido = (ac === null || ae === null || ac < 0 || ae < 0) ? true : ac === ae;
  if (!mismoEncendido || re < rc) return { estado: 'reinicio' };
  return { estado: 'ok', hora: new Date(ahora.getTime() - (re - rc)) };
}

/* ---------- Horario ---------- */

/** { entrada: 'HH:mm' | '', salida: 'HH:mm' | '', dias: [1..7] (1 = lunes … 7 = domingo), diasTexto } */
function horarioDe_(entrada, salida, dias) {
  const texto = String(dias || '').trim();
  return { entrada: horaTexto_(entrada), salida: horaTexto_(salida), dias: diasLaborales_(texto), diasTexto: texto || 'L-D' };
}

/** '8:00', '08:00:00', '5:30 p. m.' → 'HH:mm'; vacío o inválido → ''. */
function horaTexto_(v) {
  const s = String(v || '').trim().toLowerCase();
  const m = s.match(/(\d{1,2})(?::(\d{2}))?/);
  if (!m) return '';
  let h = Number(m[1]);
  const min = Number(m[2] || 0);
  if (/p\.?\s*m/.test(s) && h < 12) h += 12;
  if (/a\.?\s*m/.test(s) && h === 12) h = 0;
  if (h > 23 || min > 59) return '';
  return ('0' + h).slice(-2) + ':' + ('0' + min).slice(-2);
}

/** 'L-V', 'L-S', 'L,M,X,J,V', 'Lun-Vie'… → [1..7]. Vacío → todos los días. */
function diasLaborales_(texto) {
  const todos = [1, 2, 3, 4, 5, 6, 7];
  const s = String(texto || '').toUpperCase()
    .normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\s+/g, '');
  if (!s) return todos;
  const dia = t => {
    const pref = { LU: 1, MA: 2, MI: 3, JU: 4, VI: 5, SA: 6, DO: 7 };
    if (t.length >= 2 && pref[t.slice(0, 2)]) return pref[t.slice(0, 2)];
    return { L: 1, M: 2, X: 3, J: 4, V: 5, S: 6, D: 7 }[t.charAt(0)] || null;
  };
  const res = [];
  s.split(/[,;\/]+/).filter(Boolean).forEach(parte => {
    const [a, b] = parte.split('-');
    const ini = dia(a);
    if (!ini) return;
    const fin = b ? dia(b) : ini;
    if (!fin) return;
    for (let d = ini, n = 0; n < 7; d = d % 7 + 1, n++) {
      if (res.indexOf(d) < 0) res.push(d);
      if (d === fin) break;
    }
  });
  return res.length ? res.sort() : todos;
}

/** Día de la semana de 'yyyy-MM-dd' con 1 = lunes … 7 = domingo. */
function diaSemana_(fecha) {
  const p = fecha.split('-').map(Number);
  const d = new Date(Date.UTC(p[0], p[1] - 1, p[2])).getUTCDay();
  return d === 0 ? 7 : d;
}

/* ============================================================
 *  ARCHIVO HISTÓRICO
 *  Para que la hoja Registros no crezca sin límite, cada mes se mueven
 *  las checadas de meses anteriores a "Checador Asistencia - Histórico <año>"
 *  (en la misma carpeta de Drive). Las ligas a fotos y mapas se conservan.
 * ============================================================ */

function archivarRegistros() {
  const n = archivarRegistros_();
  try {
    SpreadsheetApp.getActive().toast(n + ' registro(s) movido(s) al archivo histórico', 'Checador');
  } catch (e) { /* ejecución automática: sin pantalla */ }
}

function archivarRegistros_() {
  const ss = SpreadsheetApp.getActive();
  const hoja = ss.getSheetByName(HOJA.REGISTROS);
  const ultima = hoja.getLastRow();
  if (ultima < 2) return 0;

  const corte = corteArchivo_();
  const nCol = COLS.REGISTROS.length;
  const cFecha = COLS.REGISTROS.indexOf('Fecha');

  const lock = LockService.getScriptLock();
  lock.waitLock(60000);
  try {
    const rango = hoja.getRange(2, 1, ultima - 1, nCol);
    const valores = rango.getValues();
    const formulas = rango.getFormulas();
    const fechas = rango.getDisplayValues().map(r => r[cFecha]);
    const filas = valores.map((r, i) => r.map((v, j) => formulas[i][j] || v));

    const quedan = [], porAnio = {};
    filas.forEach((r, i) => {
      const f = fechas[i];
      if (/^\d{4}-\d{2}-\d{2}$/.test(f) && f < corte) {
        const anio = f.slice(0, 4);
        (porAnio[anio] = porAnio[anio] || []).push(r);
      } else {
        quedan.push(r);
      }
    });
    const movidos = filas.length - quedan.length;
    if (!movidos) return 0;

    // 1) Copiar al histórico de cada año
    Object.keys(porAnio).forEach(anio => {
      const destino = hojaHistorica_(anio);
      destino.getRange(destino.getLastRow() + 1, 1, porAnio[anio].length, nCol).setValues(porAnio[anio]);
    });
    SpreadsheetApp.flush();

    // 2) Dejar en Registros solo lo reciente
    rango.clearContent();
    if (quedan.length) hoja.getRange(2, 1, quedan.length, nCol).setValues(quedan);
    // se borran las filas sobrantes (siempre queda al menos una fila vacía bajo el encabezado)
    const desde = Math.max(quedan.length + 2, 3);
    if (ultima >= desde) hoja.deleteRows(desde, ultima - desde + 1);
    return movidos;
  } finally {
    lock.releaseLock();
  }
}

/** Primer día ('yyyy-MM-dd') del periodo que se conserva en Registros; lo anterior está en el histórico. */
function corteArchivo_() {
  const hoy = new Date();
  return Utilities.formatDate(
    new Date(hoy.getFullYear(), hoy.getMonth() - (MESES_EN_REGISTROS - 1), 1), TZ, 'yyyy-MM-dd');
}

/** Hoja "Registros" del archivo histórico de un año (lo crea si no existe). */
function hojaHistorica_(anio) {
  const props = PropertiesService.getScriptProperties();
  const clave = 'HISTORICO_' + anio;
  let libro = null;
  const id = props.getProperty(clave);
  if (id) {
    try { libro = SpreadsheetApp.openById(id); } catch (e) { libro = null; }
  }
  if (!libro) {
    libro = SpreadsheetApp.create('Checador Asistencia - Histórico ' + anio);
    libro.setSpreadsheetTimeZone(TZ);
    const archivo = DriveApp.getFileById(libro.getId());
    const padres = DriveApp.getFileById(SpreadsheetApp.getActive().getId()).getParents();
    if (padres.hasNext()) archivo.moveTo(padres.next());
    const h = libro.getSheets()[0].setName(HOJA.REGISTROS);
    h.getRange(1, 1, 1, COLS.REGISTROS.length).setValues([COLS.REGISTROS])
      .setFontWeight('bold').setBackground('#704C1C').setFontColor('#F3E9D2');
    h.setFrozenRows(1);
    h.getRange('A:C').setNumberFormat('@');
    h.getRange('Q:Q').setNumberFormat('@');
    props.setProperty(clave, libro.getId());
  }
  const hojaHist = libro.getSheetByName(HOJA.REGISTROS) || libro.getSheets()[0];
  // encabezados al día (por si se agregaron columnas nuevas)
  hojaHist.getRange(1, 1, 1, COLS.REGISTROS.length).setValues([COLS.REGISTROS])
    .setFontWeight('bold').setBackground('#704C1C').setFontColor('#F3E9D2');
  return hojaHist;
}

/* ============================================================
 *  REPORTE DIARIO
 * ============================================================ */

function reporteNocturno() {
  generarReporte_(Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd'));
}

function generarReporteHoy() {
  const fecha = Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd');
  const n = generarReporte_(fecha);
  SpreadsheetApp.getActive().toast('Reporte del ' + fecha + ': ' + n + ' empleados', 'Checador');
}

function generarReporteFecha() {
  const ui = SpreadsheetApp.getUi();
  const r = ui.prompt('Reporte diario', 'Fecha (aaaa-mm-dd):', ui.ButtonSet.OK_CANCEL);
  if (r.getSelectedButton() !== ui.Button.OK) return;
  const fecha = r.getResponseText().trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha)) { ui.alert('Formato inválido. Usa aaaa-mm-dd, por ejemplo 2026-12-09.'); return; }
  if (fecha < corteArchivo_()) {
    ui.alert('Esa fecha ya está en el archivo histórico',
      'Las checadas anteriores al ' + corteArchivo_() + ' se movieron a "Checador Asistencia - Histórico". ' +
      'Su reporte ya generado se conserva tal cual en "Reporte diario" y no se puede volver a generar.',
      ui.ButtonSet.OK);
    return;
  }
  const n = generarReporte_(fecha);
  SpreadsheetApp.getActive().toast('Reporte del ' + fecha + ': ' + n + ' empleados', 'Checador');
}

/** Arma (o rehace) el resumen de un día: una fila por empleado activo o con checadas. */
function generarReporte_(fecha) {
  // Protección: una fecha archivada ya no tiene checadas en Registros; rehacerla borraría su reporte.
  if (fecha < corteArchivo_()) return 0;
  const ss = SpreadsheetApp.getActive();
  const hojaReg = ss.getSheetByName(HOJA.REGISTROS);
  // Las filas se agregan en orden de llegada: las de esta fecha empiezan en su primera aparición.
  let regs = [];
  const ultima = hojaReg.getLastRow();
  if (ultima >= 2) {
    const primera = hojaReg.getRange(2, 2, ultima - 1, 1)
      .createTextFinder(fecha).matchEntireCell(true).findNext();
    if (primera) {
      const desde = primera.getRow();
      regs = hojaReg.getRange(desde, 1, ultima - desde + 1, COLS.REGISTROS.length).getDisplayValues();
    }
  }
  const cR = indices_(COLS.REGISTROS);

  // empleados activos
  const datosU = ss.getSheetByName(HOJA.USUARIOS).getDataRange().getDisplayValues();
  const cU = indices_(COLS.USUARIOS);
  const sinHorario = horarioDe_('', '', '');
  const emp = {};
  for (let i = 1; i < datosU.length; i++) {
    const u = datosU[i];
    const usuario = normalizarUsuario_(u[cU['Usuario']]);
    if (!usuario) continue;
    const activo = String(u[cU['Activo']] || '').toLowerCase().startsWith('s');
    emp[usuario] = { usuario, nombre: String(u[cU['Nombre']]), sitio: String(u[cU['Sitio']]), activo, checadas: [],
      horario: horarioDe_(u[cU['Hora entrada']], u[cU['Hora salida']], u[cU['Días laborales']]) };
  }
  const diaSem = diaSemana_(fecha);
  regs.filter(r => r[cR['Fecha']] === fecha).forEach(r => {
    const usuario = normalizarUsuario_(r[cR['Usuario']]);
    if (!emp[usuario]) emp[usuario] = { usuario, nombre: r[cR['Nombre']], sitio: r[cR['Sitio asignado']], activo: true,
      checadas: [], horario: sinHorario };
    emp[usuario].checadas.push({ hora: r[cR['Hora']], tipo: r[cR['Tipo']], dentro: r[cR['Dentro del sitio']],
      vida: r[cR['Prueba de vida']] || '' });
  });

  const minutos = h => { const p = h.split(':').map(Number); return p[0] * 60 + p[1] + (p[2] || 0) / 60; };
  const hhmm = h => h ? h.slice(0, 5) : '';

  const filas = [];
  Object.values(emp).forEach(e => {
    const laboral = e.horario.dias.indexOf(diaSem) >= 0;
    // inactivos sin checadas y días de descanso sin checadas no aparecen
    if (!e.checadas.length && (!e.activo || !laboral)) return;
    const ch = e.checadas.sort((a, b) => a.hora.localeCompare(b.hora));
    const de = t => ch.filter(x => x.tipo === t).map(x => x.hora);
    const entrada = de(TIPOS.ENTRADA)[0] || '';
    const salidaCom = de(TIPOS.SALIDA_COMIDA)[0] || '';
    const regresoCom = de(TIPOS.REGRESO_COMIDA).slice(-1)[0] || '';
    const salida = de(TIPOS.SALIDA).slice(-1)[0] || '';
    const obs = [];
    let horas = '', comida = '';
    if (!ch.length) obs.push('Sin checadas (falta)');
    else {
      if (!entrada) obs.push('Sin entrada');
      if (!salida) obs.push('Sin salida');
      if (salidaCom && !regresoCom) obs.push('Salió a comer sin registrar regreso');
    }
    if (salidaCom && regresoCom) comida = Math.round(minutos(regresoCom) - minutos(salidaCom));
    if (entrada && salida) {
      horas = Math.round(((minutos(salida) - minutos(entrada) - (comida || 0)) / 60) * 100) / 100;
    }
    const fuera = ch.filter(x => x.dentro === 'No').length;
    const sinVida = ch.filter(x => x.vida === 'No superada' || x.vida === 'No disponible').length;
    if (sinVida) obs.push(sinVida + ' checada(s) sin prueba de vida: revisar foto');

    // Horario y retardo
    const hor = e.horario;
    const textoHorario = hor.entrada || hor.salida ? (hor.entrada || '?') + '-' + (hor.salida || '?') + ' ' + hor.diasTexto : '';
    let retardo = '';
    if (ch.length && !laboral) obs.push('Checó en día de descanso');
    if (laboral && entrada && hor.entrada) {
      const tarde = Math.floor(minutos(entrada) - minutos(hor.entrada + ':00'));
      if (tarde > TOLERANCIA_RETARDO_MIN) {
        retardo = tarde;
        obs.push('Retardo de ' + tarde + ' min');
      }
    }
    filas.push([fecha, e.usuario, e.nombre, e.sitio, hhmm(entrada), hhmm(salidaCom), hhmm(regresoCom), hhmm(salida),
      horas, comida, fuera, obs.join('; '), textoHorario, retardo]);
  });
  filas.sort((a, b) => (a[3] + a[2]).localeCompare(b[3] + b[2]));

  // reemplaza las filas de esa fecha
  const hojaRep = ss.getSheetByName(HOJA.REPORTE);
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    if (hojaRep.getLastRow() > 1) {
      const fechas = hojaRep.getRange(2, 1, hojaRep.getLastRow() - 1, 1).getDisplayValues();
      for (let i = fechas.length - 1; i >= 0; i--) if (fechas[i][0] === fecha) hojaRep.deleteRow(i + 2);
    }
    if (filas.length) {
      hojaRep.getRange(hojaRep.getLastRow() + 1, 1, filas.length, COLS.REPORTE.length).setValues(filas);
    }
  } finally {
    lock.releaseLock();
  }
  return filas.length;
}
