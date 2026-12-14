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
const VERSION_BACKEND = '1.1';

const HOJA = {
  SITIOS: 'Sitios',
  USUARIOS: 'Usuarios',
  REGISTROS: 'Registros',
  REPORTE: 'Reporte diario',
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
    'Enviado sin señal', 'Hora de recepción', 'Observaciones', 'Dispositivo', 'Versión app'],
  REPORTE: ['Fecha', 'Usuario', 'Nombre', 'Sitio', 'Entrada', 'Salida a comer', 'Regreso de comer', 'Salida',
    'Horas trabajadas', 'Minutos de comida', 'Checadas fuera del sitio', 'Observaciones', 'Horario', 'Retardo (min)'],
};

const MAX_INTENTOS_LOGIN = 5;          // intentos fallidos antes de bloquear
const MINUTOS_BLOQUEO = 15;
const MIN_LARGO_CONTRASENA = 4;
const TOLERANCIA_RELOJ_MIN = 10;       // diferencia permitida entre hora del teléfono y del servidor
const TOLERANCIA_RETARDO_MIN = 10;     // minutos después de la hora de entrada antes de contar retardo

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
    .addToUi();
}

/** Cifra la contraseña en cuanto se escribe en la columna "Contraseña nueva". */
function onEdit(e) {
  try {
    const hoja = e.range.getSheet();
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

  return { ok: true, token: token, usuario: usuario, nombre: u.nombre, sitio: sitio_(u.sitio), horario: u.horario };
}

function estado_(req) {
  const u = autenticar_(req);
  if (u.error) return { ok: false, error: u.error, sesionInvalida: true };
  const hoy = Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd');
  return { ok: true, nombre: u.nombre, sitio: sitio_(u.sitio), horario: u.horario, hoy: hoy,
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
  const capturado = req.capturadoEn ? new Date(Number(req.capturadoEn)) : ahora;
  const fecha = Utilities.formatDate(capturado, TZ, 'yyyy-MM-dd');
  const hora = Utilities.formatDate(capturado, TZ, 'HH:mm:ss');
  const offline = req.offline === true;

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

  const obs = [];
  if (!offline && Math.abs(ahora - capturado) > TOLERANCIA_RELOJ_MIN * 60000) {
    obs.push('La hora del teléfono no coincide con la del servidor');
  }
  if (req.simulada === true) obs.push('Posible ubicación falsa (GPS simulado)');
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

function existeRegistro_(id) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.REGISTROS);
  if (hoja.getLastRow() < 2) return false;
  return hoja.getRange(2, 1, hoja.getLastRow() - 1, 1)
    .createTextFinder(id).matchEntireCell(true).findNext() !== null;
}

function registrosDe_(usuario, fecha) {
  const hoja = SpreadsheetApp.getActive().getSheetByName(HOJA.REGISTROS);
  if (hoja.getLastRow() < 2) return [];
  const datos = hoja.getRange(2, 1, hoja.getLastRow() - 1, 8).getDisplayValues();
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
  const n = generarReporte_(fecha);
  SpreadsheetApp.getActive().toast('Reporte del ' + fecha + ': ' + n + ' empleados', 'Checador');
}

/** Arma (o rehace) el resumen de un día: una fila por empleado activo o con checadas. */
function generarReporte_(fecha) {
  const ss = SpreadsheetApp.getActive();
  const hojaReg = ss.getSheetByName(HOJA.REGISTROS);
  const regs = hojaReg.getLastRow() < 2 ? [] :
    hojaReg.getRange(2, 1, hojaReg.getLastRow() - 1, COLS.REGISTROS.length).getDisplayValues();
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
    emp[usuario].checadas.push({ hora: r[cR['Hora']], tipo: r[cR['Tipo']], dentro: r[cR['Dentro del sitio']] });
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
