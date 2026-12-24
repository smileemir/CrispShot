import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case en = "en"
    case tr = "tr"
    case de = "de"
    case fr = "fr"
    case es = "es"

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .en: return "English"
        case .tr: return "Türkçe"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }
}

/// Idiomatic, hand-crafted multi-language strings (default: English).
public enum L10n {
    public static var language: AppLanguage {
        AppSettings.shared.language
    }

    private static func pick(en: String, tr: String, de: String, fr: String, es: String) -> String {
        switch language {
        case .en: return en
        case .tr: return tr
        case .de: return de
        case .fr: return fr
        case .es: return es
        }
    }

    // MARK: - Menu Bar
    public static var menuCaptureArea: String {
        pick(en: "Capture Area", tr: "Alan Yakala", de: "Bereich aufnehmen", fr: "Capturer une zone", es: "Capturar área")
    }
    public static var menuCopyFullScreen: String {
        pick(en: "Copy Full Screen", tr: "Tam Ekranı Kopyala", de: "Gesamten Bildschirm kopieren", fr: "Copier tout l'écran", es: "Copiar pantalla completa")
    }
    public static var menuScrollCapture: String {
        pick(en: "Capture Scrolling Page", tr: "Tam Sayfa (Scroll) Yakala", de: "Scrollende Seite aufnehmen", fr: "Capturer une page entière", es: "Capturar página completa")
    }
    public static var menuRecordArea: String {
        pick(en: "Record Screen Area", tr: "Ekran Videosu Çek", de: "Bildschirmbereich aufnehmen", fr: "Enregistrer une zone vidéo", es: "Grabar área de pantalla")
    }
    public static var menuStopRecording: String {
        pick(en: "Stop Recording", tr: "Kaydı Durdur", de: "Aufnahme stoppen", fr: "Arrêter l'enregistrement", es: "Detener grabación")
    }
    public static var menuPauseRecording: String {
        pick(en: "Pause Recording", tr: "Kaydı Duraklat", de: "Aufnahme pausieren", fr: "Mettre en pause", es: "Pausar grabación")
    }
    public static var menuResumeRecording: String {
        pick(en: "Resume Recording", tr: "Kayda Devam Et", de: "Aufnahme fortsetzen", fr: "Reprendre l'enregistrement", es: "Reanudar grabación")
    }
    public static var menuRevealLast: String {
        pick(en: "Reveal Last Capture in Finder", tr: "Son Kaydı Finder'da Göster", de: "Letzte Aufnahme im Finder zeigen", fr: "Afficher la dernière capture dans le Finder", es: "Mostrar última captura en Finder")
    }
    public static func menuRevealLastNamed(_ name: String) -> String {
        pick(
            en: "Reveal \"\(name)\"",
            tr: "\"\(name)\" Dosyasını Göster",
            de: "„\(name)“ im Finder zeigen",
            fr: "Afficher « \(name) »",
            es: "Mostrar «\(name)»"
        )
    }
    public static var menuOpenScreenshotsFolder: String {
        pick(en: "Open Screenshots Folder", tr: "Görsel Klasörünü Aç", de: "Bildschirmfoto-Ordner öffnen", fr: "Ouvrir le dossier des captures", es: "Abrir carpeta de capturas")
    }
    public static var menuOpenVideosFolder: String {
        pick(en: "Open Videos Folder", tr: "Video Klasörünü Aç", de: "Video-Ordner öffnen", fr: "Ouvrir le dossier des vidéos", es: "Abrir carpeta de vídeos")
    }
    public static var menuDPIMode: String {
        pick(en: "Retina DPI (Lossless PNG)", tr: "Retina DPI (Kayıpsız PNG)", de: "Retina-DPI (Verlustfreies PNG)", fr: "DPI Retina (PNG sans perte)", es: "DPI Retina (PNG sin pérdida)")
    }
    public static var menuPreferences: String {
        pick(en: "Settings…", tr: "Ayarlar…", de: "Einstellungen…", fr: "Réglages…", es: "Ajustes…")
    }
    public static var menuQuit: String {
        pick(en: "Quit CrispShot", tr: "CrispShot'tan Çık", de: "CrispShot beenden", fr: "Quitter CrispShot", es: "Salir de CrispShot")
    }
    public static func menuTooltip(_ shortcut: String) -> String {
        pick(
            en: "CrispShot — Lossless Screenshots & Video (\(shortcut))",
            tr: "CrispShot — Kayıpsız Ekran Görüntüsü & Video (\(shortcut))",
            de: "CrispShot — Verlustfreie Screenshots & Videos (\(shortcut))",
            fr: "CrispShot — Captures & vidéos sans perte (\(shortcut))",
            es: "CrispShot — Capturas y vídeos sin pérdida (\(shortcut))"
        )
    }

    // MARK: - Overlay Hints & Actions
    public static var hintScreenshotDrag: String {
        pick(
            en: "Drag to select  •  Full Screen: Space  •  Cancel: Esc",
            tr: "Alan seçmek için sürükleyin  •  Tam Ekran: Space  •  İptal: Esc",
            de: "Ziehen zum Auswählen  •  Vollbild: Leertaste  •  Abbrechen: Esc",
            fr: "Glissez pour sélectionner  •  Plein écran : Espace  •  Annuler : Échap",
            es: "Arrastra para seleccionar  •  Pantalla completa: Espacio  •  Cancelar: Esc"
        )
    }
    public static var hintVideoDrag: String {
        pick(
            en: "Drag area to record  •  Full Screen: Space  •  Cancel: Esc",
            tr: "Video çekilecek alanı sürükleyin  •  Tam Ekran: Space  •  İptal: Esc",
            de: "Aufnahmebereich aufziehen  •  Vollbild: Leertaste  •  Abbrechen: Esc",
            fr: "Tracez la zone à enregistrer  •  Plein écran : Espace  •  Annuler : Échap",
            es: "Arrastra la zona a grabar  •  Pantalla completa: Espacio  •  Cancelar: Esc"
        )
    }
    public static var hintScrollDrag: String {
        pick(
            en: "Drag webpage/area to scroll capture  •  Full Screen: Space  •  Cancel: Esc",
            tr: "Tam sayfa yakalanacak alanı sürükleyin  •  Tam Ekran: Space  •  İptal: Esc",
            de: "Webseite/Bereich zum Scrollen aufziehen  •  Vollbild: Leertaste  •  Abbrechen: Esc",
            fr: "Tracez la page à capturer en défilement  •  Plein écran : Espace  •  Annuler : Échap",
            es: "Arrastra la página a capturar  •  Pantalla completa: Espacio  •  Cancelar: Esc"
        )
    }
    public static var actionCopy: String {
        pick(en: "Copy (⌘C)", tr: "Kopyala (⌘C)", de: "Kopieren (⌘C)", fr: "Copier (⌘C)", es: "Copiar (⌘C)")
    }
    public static var actionSave: String {
        pick(en: "Save (⌘S)", tr: "Kaydet (⌘S)", de: "Sichern (⌘S)", fr: "Enregistrer (⌘S)", es: "Guardar (⌘S)")
    }
    public static var actionSaveAs: String {
        pick(en: "Save As… (⌘⇧S)", tr: "Farklı Kaydet… (⌘⇧S)", de: "Sichern unter… (⌘⇧S)", fr: "Enregistrer sous… (⌘⇧S)", es: "Guardar como… (⌘⇧S)")
    }
    public static var actionRecordSelected: String {
        pick(en: "Record Video", tr: "Video Kaydet", de: "Video aufnehmen", fr: "Enregistrer la vidéo", es: "Grabar vídeo")
    }
    public static var actionScrollCapture: String {
        pick(en: "Scroll Capture (Full Page)", tr: "Tam Sayfa Yakala (Scroll)", de: "Scroll-Aufnahme (Ganze Seite)", fr: "Capture défilante (Page entière)", es: "Captura completa (Scroll)")
    }
    public static var actionStartScrollCapture: String {
        pick(en: "Start Scroll Capture (Enter)", tr: "Tam Sayfa Yakalamayı Başlat (Enter)", de: "Scroll-Aufnahme starten (⏎)", fr: "Démarrer la capture (Entrée)", es: "Iniciar captura completa (Enter)")
    }
    public static var scrollCaptureTitle: String {
        pick(en: "Scrolling Capture", tr: "Tam Sayfa Yakalama", de: "Scroll-Aufnahme", fr: "Capture défilante", es: "Captura con scroll")
    }
    public static var scrollEditorTitle: String {
        pick(en: "CrispShot Full-Page Editor", tr: "CrispShot Tam Sayfa Düzenleyici", de: "CrispShot Seiten-Editor", fr: "Éditeur pleine page CrispShot", es: "Editor de página completa CrispShot")
    }
    public static var scrollDoneButton: String {
        pick(en: "Done", tr: "Bitir", de: "Fertig", fr: "Terminer", es: "Listo")
    }
    public static var scrollPauseAuto: String {
        pick(en: "Pause Auto", tr: "Oto Duraklat", de: "Auto pausieren", fr: "Pause auto", es: "Pausar auto")
    }
    public static var scrollResumeAuto: String {
        pick(en: "Auto-Scroll", tr: "Otomatik Kaydır", de: "Auto-Scroll", fr: "Défilement auto", es: "Auto-Scroll")
    }
    public static var scrollEnableAuto: String {
        pick(en: "Enable Auto-Scroll", tr: "Oto-Kaydırmayı Aç", de: "Auto-Scroll erlauben", fr: "Activer Auto-Scroll", es: "Activar Auto-Scroll")
    }
    public static var scrollStatusAuto: String {
        pick(en: "Auto-scrolling… (Enter to finish)", tr: "Otomatik kaydırılıyor… (Enter: Bitir)", de: "Automatisches Scrollen… (⏎ Fertig)", fr: "Défilement auto… (Entrée : Fin)", es: "Desplazando… (Enter: Listo)")
    }
    public static var scrollStatusManual: String {
        pick(en: "Scroll down manually, then press Enter", tr: "Aşağı kaydırın, bitince Enter'a basın", de: "Nach unten scrollen, dann ⏎ drücken", fr: "Faites défiler vers le bas, puis Entrée", es: "Desplaza hacia abajo y pulsa Enter")
    }
    public static var scrollAccessibilityNeeded: String {
        pick(en: "Allow Accessibility for Auto-Scroll (or scroll manually)", tr: "Oto-Kaydırma için Erişilebilirlik izni verin (veya elle kaydırın)", de: "Bedienungshilfen für Auto-Scroll erlauben (oder manuell scrollen)", fr: "Autorisez Accessibilité pour Auto-Scroll (ou défilez manuellement)", es: "Permite Accesibilidad para Auto-Scroll (o haz scroll manual)")
    }
    public static var scrollReachedBottom: String {
        pick(en: "Reached bottom — opening editor…", tr: "Sayfa sonuna ulaşıldı — açılıyor…", de: "Seitenende erreicht — Editor öffnet…", fr: "Bas de page atteint — ouverture…", es: "Fin de página — abriendo editor…")
    }
    public static var scrollMaxHeightReached: String {
        pick(en: "Max height reached — click Done", tr: "Maksimum boyuta ulaşıldı — Bitir'e basın", de: "Maximale Höhe erreicht — Fertig klicken", fr: "Hauteur max atteinte — cliquez Terminer", es: "Altura máxima alcanzada — pulsa Listo")
    }
    public static var scrollSizeHint: String {
        pick(en: "Brush/Text Size (⌘ + Scroll or [ ])", tr: "Kalınlık / Boyut (⌘ + Tekerlek veya [ ])", de: "Stärke / Größe (⌘ + Scrollen oder [ ])", fr: "Taille (⌘ + Molette ou [ ])", es: "Grosor / Tamaño (⌘ + Rueda o [ ])")
    }
    public static var actionStartRecording: String {
        pick(en: "Start Recording (Enter)", tr: "Kaydı Başlat (Enter)", de: "Aufnahme starten (⏎)", fr: "Démarrer (Entrée)", es: "Iniciar grabación (Enter)")
    }
    public static var actionCancel: String {
        pick(en: "Cancel (Esc)", tr: "İptal (Esc)", de: "Abbrechen (Esc)", fr: "Annuler (Échap)", es: "Cancelar (Esc)")
    }

    // MARK: - Annotation Tools
    public static var toolSelect: String {
        pick(en: "Select / Move (V)", tr: "Seç / Taşı (V)", de: "Auswählen / Bewegen (V)", fr: "Sélectionner / Déplacer (V)", es: "Seleccionar / Mover (V)")
    }
    public static var toolArrow: String {
        pick(en: "Arrow (A)", tr: "Ok (A)", de: "Pfeil (A)", fr: "Flèche (A)", es: "Flecha (A)")
    }
    public static var toolRectangle: String {
        pick(en: "Rectangle (R)", tr: "Dikdörtgen (R)", de: "Rechteck (R)", fr: "Rectangle (R)", es: "Rectángulo (R)")
    }
    public static var toolPen: String {
        pick(en: "Pen (P)", tr: "Kalem (P)", de: "Stift (P)", fr: "Stylo (P)", es: "Lápiz (P)")
    }
    public static var toolText: String {
        pick(en: "Text (T)", tr: "Metin (T)", de: "Text (T)", fr: "Texte (T)", es: "Texto (T)")
    }
    public static var toolRedact: String {
        pick(en: "Redact (B)", tr: "Karala / Sansürle (B)", de: "Schwärzen (B)", fr: "Caviarder (B)", es: "Censurar (B)")
    }
    public static var toolLine: String {
        pick(en: "Line (L)", tr: "Çizgi (L)", de: "Linie (L)", fr: "Ligne (L)", es: "Línea (L)")
    }
    public static var toolEllipse: String {
        pick(en: "Circle / Ellipse (O)", tr: "Daire / Elips (O)", de: "Kreis / Ellipse (O)", fr: "Cercle / Ellipse (O)", es: "Círculo / Elipse (O)")
    }
    public static var toolHighlighter: String {
        pick(en: "Highlighter (H)", tr: "Fosforlu Kalem (H)", de: "Textmarker (H)", fr: "Surligneur (H)", es: "Resaltador (H)")
    }
    public static var toolBlur: String {
        pick(en: "Pixelate Blur (M)", tr: "Mozaik Bulanıklaştır (M)", de: "Verpixeln (M)", fr: "Flouter (M)", es: "Pixelar (M)")
    }
    public static var toolMore: String {
        pick(en: "More Tools", tr: "Diğer Araçlar", de: "Weitere Werkzeuge", fr: "Plus d'outils", es: "Más herramientas")
    }
    public static var toolColor: String {
        pick(en: "Color", tr: "Renk", de: "Farbe", fr: "Couleur", es: "Color")
    }
    public static func toolStroke(_ width: CGFloat) -> String {
        let formatted = String(format: "%.1f", width).replacingOccurrences(of: ".0", with: "")
        return pick(
            en: "Size: \(formatted) pt (Scroll / [ ])",
            tr: "Kalınlık: \(formatted) pt (Tekerlek / [ ])",
            de: "Stärke: \(formatted) pt (Scrollen / [ ])",
            fr: "Épaisseur : \(formatted) pt (Molette / [ ])",
            es: "Grosor: \(formatted) pt (Rueda / [ ])"
        )
    }
    public static var toolUndo: String {
        pick(en: "Undo (⌘Z)", tr: "Geri Al (⌘Z)", de: "Widerrufen (⌘Z)", fr: "Annuler (⌘Z)", es: "Deshacer (⌘Z)")
    }
    public static var toolRedo: String {
        pick(en: "Redo (⌘⇧Z)", tr: "Yinele (⌘⇧Z)", de: "Wiederholen (⌘⇧Z)", fr: "Rétablir (⌘⇧Z)", es: "Rehacer (⌘⇧Z)")
    }
    public static var toolClear: String {
        pick(en: "Clear All", tr: "Tümünü Temizle", de: "Alles löschen", fr: "Tout effacer", es: "Borrar todo")
    }
    public static var textPlaceholder: String {
        pick(en: "Type here…", tr: "Metin yazın…", de: "Text eingeben…", fr: "Saisir du texte…", es: "Escribe aquí…")
    }

    // MARK: - Video Controls
    public static var videoDrawToggle: String {
        pick(en: "Draw on Video (Esc to exit)", tr: "Video Üzerine Çiz (Esc: Çık)", de: "Im Video zeichnen (Esc: Beenden)", fr: "Annoter la vidéo (Échap : Quitter)", es: "Dibujar en vídeo (Esc: Salir)")
    }
    public static var videoStopTooltip: String {
        pick(en: "Stop & Save Recording", tr: "Kaydı Durdur ve Kaydet", de: "Aufnahme stoppen & sichern", fr: "Arrêter et enregistrer", es: "Detener y guardar")
    }
    public static var videoPauseTooltip: String {
        pick(en: "Pause Recording", tr: "Kaydı Duraklat", de: "Aufnahme pausieren", fr: "Mettre en pause", es: "Pausar grabación")
    }
    public static var videoResumeTooltip: String {
        pick(en: "Resume Recording", tr: "Kayda Devam Et", de: "Aufnahme fortsetzen", fr: "Reprendre", es: "Reanudar")
    }
    public static func videoCursorTooltip(_ visible: Bool) -> String {
        if visible {
            return pick(en: "Cursor in Video: Visible", tr: "Videoda İmleç: Görünür", de: "Mauszeiger im Video: Sichtbar", fr: "Curseur vidéo : Visible", es: "Cursor en vídeo: Visible")
        }
        return pick(en: "Cursor in Video: Hidden", tr: "Videoda İmleç: Gizli", de: "Mauszeiger im Video: Ausgeblendet", fr: "Curseur vidéo : Masqué", es: "Cursor en vídeo: Oculto")
    }
    public static func videoMaxDrawingsTooltip(_ maxCount: Int) -> String {
        if maxCount <= 0 {
            return pick(en: "Temporary Drawings: Unlimited (click to limit)", tr: "Geçici Çizim: Sınırsız (sınırlamak için tıklayın)", de: "Zeichnungen: Unbegrenzt", fr: "Dessins simultanés : Illimité", es: "Dibujos simultáneos: Ilimitado")
        }
        if maxCount == 1 {
            return pick(en: "Temporary Drawings: Max 1 (replaces previous)", tr: "Geçici Çizim: Maks. 1 (önceki otomatik silinir)", de: "Zeichnungen: Max. 1 (ersetzt vorherige)", fr: "Dessins simultanés : Max 1 (remplace le précédent)", es: "Dibujos simultáneos: Máx. 1 (reemplaza el anterior)")
        }
        return pick(
            en: "Temporary Drawings: Max \(maxCount) at once",
            tr: "Geçici Çizim: Aynı anda maks. \(maxCount)",
            de: "Zeichnungen: Max. \(maxCount) gleichzeitig",
            fr: "Dessins simultanés : Max \(maxCount)",
            es: "Dibujos simultáneos: Máx. \(maxCount) a la vez"
        )
    }
    public static var videoCopiedTag: String {
        pick(en: "Copied to Clipboard", tr: "Panoya Kopyalandı", de: "Kopiert", fr: "Copié", es: "Copiado")
    }
    public static var videoMicSwitchedTitle: String {
        pick(en: "Microphone Switched", tr: "Mikrofon Değiştirildi", de: "Mikrofon gewechselt", fr: "Micro changé", es: "Micrófono cambiado")
    }
    public static func videoHideNotificationsTooltip(_ hidden: Bool) -> String {
        if hidden {
            return pick(en: "Notifications Hidden in Video", tr: "Bildirimler Videoda Gizli", de: "Mitteilungen im Video ausgeblendet", fr: "Notifications masquées dans la vidéo", es: "Notificaciones ocultas en vídeo")
        }
        return pick(en: "Notifications Visible in Video", tr: "Bildirimler Videoda Görünür", de: "Mitteilungen im Video sichtbar", fr: "Notifications visibles dans la vidéo", es: "Notificaciones visibles en vídeo")
    }
    public static var videoClearDrawings: String {
        pick(en: "Clear Video Drawings", tr: "Çizimleri Temizle", de: "Zeichnungen entfernen", fr: "Effacer les annotations", es: "Borrar dibujos")
    }
    public static func videoSystemAudioTooltip(_ enabled: Bool) -> String {
        if enabled {
            return pick(en: "System Audio: On", tr: "Sistem Sesi: Açık", de: "Systemaudio: Ein", fr: "Audio système : Activé", es: "Audio del sistema: Activo")
        }
        return pick(en: "System Audio: Off", tr: "Sistem Sesi: Kapalı", de: "Systemaudio: Aus", fr: "Audio système : Désactivé", es: "Audio del sistema: Silenciado")
    }
    public static func videoMicTooltip(_ enabled: Bool, deviceName: String?) -> String {
        let suffix = (deviceName != nil && !deviceName!.isEmpty) ? " (\(deviceName!))" : ""
        if enabled {
            return pick(en: "Microphone: On\(suffix)", tr: "Mikrofon: Açık\(suffix)", de: "Mikrofon: Ein\(suffix)", fr: "Micro : Activé\(suffix)", es: "Micrófono: Activo\(suffix)")
        }
        return pick(en: "Microphone: Off", tr: "Mikrofon: Kapalı", de: "Mikrofon: Aus", fr: "Micro : Désactivé", es: "Micrófono: Silenciado")
    }
    public static var videoRecordingToastTitle: String {
        pick(en: "Recording Saved", tr: "Video Kaydedildi", de: "Video gesichert", fr: "Vidéo enregistrée", es: "Vídeo guardado")
    }
    public static var videoSavingTitle: String {
        pick(en: "Finalizing Video…", tr: "Video Hazırlanıyor…", de: "Video wird fertiggestellt…", fr: "Finalisation de la vidéo…", es: "Finalizando vídeo…")
    }

    // MARK: - Toasts & Alerts
    public static var toastCopiedTitle: String {
        pick(en: "Copied to Clipboard", tr: "Panoya Kopyalandı", de: "In Zwischenablage kopiert", fr: "Copié dans le presse-papiers", es: "Copiado al portapapeles")
    }
    public static var toastFullScreenCopiedTitle: String {
        pick(en: "Full Screen Copied", tr: "Tam Ekran Kopyalandı", de: "Vollbild kopiert", fr: "Plein écran copié", es: "Pantalla completa copiada")
    }
    public static func toastSavedTitle(_ filename: String) -> String {
        pick(
            en: "Saved: \(filename)",
            tr: "Kaydedildi: \(filename)",
            de: "Gesichert: \(filename)",
            fr: "Enregistré : \(filename)",
            es: "Guardado: \(filename)"
        )
    }
    public static var losslessTag: String {
        pick(en: "Lossless PNG", tr: "%100 Kayıpsız PNG", de: "Verlustfreies PNG", fr: "PNG sans perte", es: "PNG sin pérdida")
    }
    public static var savePanelTitle: String {
        pick(en: "Save Lossless PNG Screenshot", tr: "Kayıpsız PNG Olarak Kaydet", de: "Verlustfreies PNG sichern", fr: "Enregistrer en PNG sans perte", es: "Guardar captura PNG sin pérdida")
    }
    public static var permissionTitle: String {
        pick(en: "Screen Recording Permission Required", tr: "Ekran Kaydı İzni Gerekli", de: "Bildschirmaufnahme-Berechtigung erforderlich", fr: "Autorisation d'enregistrement requise", es: "Se requiere permiso de grabación de pantalla")
    }
    public static var permissionMessage: String {
        pick(
            en: "CrispShot needs macOS Screen Recording permission to capture native Retina pixels without quality loss.\n\nEnable CrispShot under System Settings → Privacy & Security → Screen & System Audio Recording, then try again.",
            tr: "CrispShot'ın %100 kayıpsız tam Retina çözünürlükte görüntü ve video yakalayabilmesi için macOS Ekran Kaydı iznine ihtiyacı var.\n\nSistem Ayarları → Gizlilik ve Güvenlik → Ekran ve Sistem Sesi Kaydı bölümünden CrispShot'ı açıp tekrar deneyin.",
            de: "CrispShot benötigt die macOS-Berechtigung „Bildschirmaufnahme“, um verlustfreie Retina-Aufnahmen zu erstellen.\n\nAktiviere CrispShot unter Systemeinstellungen → Datenschutz & Sicherheit → Bildschirm- & Systemaudioaufnahme.",
            fr: "CrispShot a besoin de l'autorisation Enregistrement de l'écran pour capturer vos pixels Retina sans perte.\n\nActivez CrispShot dans Réglages Système → Confidentialité et sécurité → Enregistrement de l'écran et de l'audio système.",
            es: "CrispShot necesita permiso de Grabación de pantalla para capturar píxeles Retina sin pérdida de calidad.\n\nActiva CrispShot en Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla y audio del sistema."
        )
    }
    public static var openSystemSettings: String {
        pick(en: "Open System Settings", tr: "Sistem Ayarlarını Aç", de: "Systemeinstellungen öffnen", fr: "Ouvrir Réglages Système", es: "Abrir Ajustes del Sistema")
    }
    public static var cancelButton: String {
        pick(en: "Cancel", tr: "Vazgeç", de: "Abbrechen", fr: "Annuler", es: "Cancelar")
    }
    public static var okButton: String {
        pick(en: "OK", tr: "Tamam", de: "OK", fr: "OK", es: "Aceptar")
    }
    public static var errorTitle: String {
        pick(en: "CrispShot Error", tr: "CrispShot Hatası", de: "CrispShot-Fehler", fr: "Erreur CrispShot", es: "Error de CrispShot")
    }

    // MARK: - DPI & Video Quality Names
    public static func dpiName(_ mode: DPIMode) -> String {
        switch mode {
        case .retinaNative:
            return pick(
                en: "Full Pixels + Retina 144 DPI (Recommended)",
                tr: "Tam Piksel + Retina 144 DPI (Önerilen)",
                de: "Volle Pixel + Retina 144 DPI (Empfohlen)",
                fr: "Pixels natifs + Retina 144 DPI (Recommandé)",
                es: "Píxeles completos + Retina 144 DPI (Recomendado)"
            )
        case .raw72DPI:
            return pick(
                en: "Raw Pixels + 72 DPI (2x Scale)",
                tr: "Ham Piksel + 72 DPI (2x Ölçek)",
                de: "Rohpixel + 72 DPI (2× Maßstab)",
                fr: "Pixels bruts + 72 DPI (Échelle 2×)",
                es: "Píxeles puros + 72 DPI (Escala 2×)"
            )
        }
    }

    public static func dpiSubtitle(_ mode: DPIMode) -> String {
        switch mode {
        case .retinaNative:
            return pick(
                en: "Preserves 100% of physical Retina pixels while pasting at true 1:1 visual size across apps.",
                tr: "%100 fiziksel piksel korunur; yapıştırılan uygulamalarda birebir gerçek boyutta ve tam net görünür.",
                de: "Behält 100 % aller physischen Retina-Pixel bei und fügt Bilder in exakter 1:1-Größe ein.",
                fr: "Conserve 100 % des pixels Retina tout en collant à la taille réelle 1:1 dans vos apps.",
                es: "Conserva el 100 % de los píxeles Retina y pega la imagen a tamaño real 1:1 en las apps."
            )
        case .raw72DPI:
            return pick(
                en: "Preserves 100% of physical Retina pixels tagged at 72 DPI (appears 2× larger on Retina displays).",
                tr: "%100 fiziksel piksel korunur; 72 DPI olarak işaretlenir (Retina ekranlarda 2 kat büyük görünür).",
                de: "Behält 100 % aller physischen Pixel bei, markiert mit 72 DPI (erscheint 2× größer auf Retina).",
                fr: "Conserve 100 % des pixels physiques en 72 DPI (apparaît 2× plus grand sur écran Retina).",
                es: "Conserva el 100 % de los píxeles físicos con 72 DPI (se ve al doble de tamaño en Retina)."
            )
        }
    }

    public static func videoQualityName(_ preset: VideoQualityPreset) -> String {
        switch preset {
        case .ultraHEVC:
            return pick(
                en: "Ultra Native (HEVC Max Quality · .mp4)",
                tr: "Ultra Yerel (HEVC Maksimum Kalite · .mp4)",
                de: "Ultra Nativ (HEVC Max-Qualität · .mp4)",
                fr: "Ultra Natif (HEVC Qualité Max · .mp4)",
                es: "Ultra Nativo (HEVC Calidad Máx. · .mp4)"
            )
        case .studioProRes4444:
            return pick(
                en: "Master Lossless (ProRes 4444 · .mov)",
                tr: "Stüdyo Kayıpsız (ProRes 4444 · .mov)",
                de: "Studio Verlustfrei (ProRes 4444 · .mov)",
                fr: "Master Sans Perte (ProRes 4444 · .mov)",
                es: "Máster Sin Pérdida (ProRes 4444 · .mov)"
            )
        case .compactH264:
            return pick(
                en: "Compact (H.264 High · .mp4)",
                tr: "Kompakt (H.264 Yüksek · .mp4)",
                de: "Kompakt (H.264 Hoch · .mp4)",
                fr: "Compact (H.264 Élevé · .mp4)",
                es: "Compacto (H.264 Alto · .mp4)"
            )
        }
    }

    public static func videoQualitySubtitle(_ preset: VideoQualityPreset) -> String {
        switch preset {
        case .ultraHEVC:
            return pick(
                en: "Full native Retina pixels & Display P3 color at maximum HEVC quality. Razor-sharp UI text, widely compatible.",
                tr: "Tam yerel Retina piksel ve Display P3 renk profiliyle maksimum HEVC kalitesi. Net metinler, yaygın uyumluluk.",
                de: "Volle native Retina-Pixel & Display-P3-Farben in höchster HEVC-Qualität. Gestochen scharfer Text.",
                fr: "Pixels Retina natifs et Display P3 en qualité HEVC maximale. Texte ultra-net et compatibilité étendue.",
                es: "Píxeles Retina nativos y color Display P3 en calidad HEVC máxima. Texto nítido y alta compatibilidad."
            )
        case .studioProRes4444:
            return pick(
                en: "4:4:4 full chroma with zero color subsampling. Visually indistinguishable from your live display (larger files).",
                tr: "4:4:4 tam renk örneklemesi; canlı ekrandan ayırt edilemez stüdyo kalitesi (dosya boyutu büyüktür).",
                de: "Volle 4:4:4-Farbabtastung ohne Chroma-Verlust. Vom Live-Bildschirm nicht zu unterscheiden (große Dateien).",
                fr: "Chroma complet 4:4:4 sans sous-échantillonnage. Indiscernible de l'écran en direct (fichiers volumineux).",
                es: "Croma completo 4:4:4 sin submuestreo. Indistinguible de tu pantalla real (archivos más grandes)."
            )
        case .compactH264:
            return pick(
                en: "Smaller file sizes for quick sharing while maintaining full native pixel dimensions.",
                tr: "Tam çözünürlüğü koruyarak hızlı paylaşım için daha küçük dosya boyutu sunar.",
                de: "Kleinere Dateien zum schnellen Teilen bei voller nativer Auflösung.",
                fr: "Fichiers plus légers pour un partage rapide tout en gardant la résolution native.",
                es: "Archivos más ligeros para compartir rápido manteniendo la resolución nativa."
            )
        }
    }

    // MARK: - Settings Window
    public static var settingsWindowTitle: String {
        pick(en: "CrispShot Settings", tr: "CrispShot Ayarları", de: "CrispShot Einstellungen", fr: "Réglages CrispShot", es: "Ajustes de CrispShot")
    }
    public static var settingsBannerTitle: String {
        pick(en: "CrispShot — Native Zero-Loss Capture", tr: "CrispShot — %100 Kayıpsız Yakalama", de: "CrispShot — Verlustfreie Native Aufnahme", fr: "CrispShot — Capture Native Sans Perte", es: "CrispShot — Captura Nativa Sin Pérdida")
    }
    public static var settingsBannerSubtitle: String {
        pick(
            en: "All screenshots use 100% physical Retina pixels, Display P3 color profiles, and lossless PNG by default.",
            tr: "Tüm ekran görüntüleri varsayılan olarak %100 fiziksel Retina piksel, Display P3 profili ve kayıpsız PNG kullanır.",
            de: "Alle Screenshots nutzen standardmäßig 100 % physische Retina-Pixel, Display-P3 und verlustfreies PNG.",
            fr: "Toutes les captures utilisent 100 % des pixels Retina, Display P3 et le format PNG sans perte par défaut.",
            es: "Todas las capturas usan 100 % píxeles Retina, perfil Display P3 y PNG sin pérdida por defecto."
        )
    }
    public static var settingsShortcutsSection: String {
        pick(en: "Global Shortcuts", tr: "Global Kısayollar", de: "Globale Kurzbefehle", fr: "Raccourcis globaux", es: "Atajos globales")
    }
    public static var settingsCaptureShortcut: String {
        pick(en: "Take Screenshot", tr: "Ekran Görüntüsü Al", de: "Screenshot aufnehmen", fr: "Prendre une capture", es: "Tomar captura")
    }
    public static var settingsScrollCaptureShortcut: String {
        pick(en: "Scrolling Full-Page Capture", tr: "Tam Sayfa (Scroll) Yakala", de: "Scroll-Screenshot (Ganze Seite)", fr: "Capture page entière (Scroll)", es: "Captura de página completa")
    }
    public static var settingsStartVideoShortcut: String {
        pick(en: "Start Video Recording", tr: "Video Kaydını Başlat", de: "Videoaufnahme starten", fr: "Démarrer la vidéo", es: "Iniciar grabación")
    }
    public static var settingsStopVideoShortcut: String {
        pick(en: "Stop Video Recording", tr: "Video Kaydını Bitir", de: "Videoaufnahme stoppen", fr: "Arrêter la vidéo", es: "Detener grabación")
    }
    public static var settingsUndoVideoDrawingShortcut: String {
        pick(en: "Undo Last Video Drawing", tr: "Videoda Son Çizimi Geri Al", de: "Letzte Video-Zeichnung widerrufen", fr: "Annuler le dernier dessin vidéo", es: "Deshacer último dibujo en vídeo")
    }
    public static var settingsClearVideoDrawingsShortcut: String {
        pick(en: "Clear All Video Drawings", tr: "Videodaki Tüm Çizimleri Temizle", de: "Alle Video-Zeichnungen löschen", fr: "Effacer tous les dessins vidéo", es: "Borrar todos los dibujos en vídeo")
    }
    public static var settingsVideoDrawHotkeyHint: String {
        pick(
            en: "Video drawing shortcuts are active only while recording so they never conflict with other apps.",
            tr: "Video çizim kısayolları yalnızca kayıt sırasında aktiftir; normal kullanımda diğer uygulamalarla çakışmaz.",
            de: "Video-Zeichenkürzel sind nur während einer Aufnahme aktiv und stören keine anderen Apps.",
            fr: "Les raccourcis de dessin vidéo ne sont actifs que pendant l'enregistrement.",
            es: "Los atajos de dibujo en vídeo solo se activan durante la grabación."
        )
    }
    public static var settingsSameKeyHint: String {
        pick(
            en: "Tip: Assign the same shortcut to Start & Stop if you prefer a single toggle key.",
            tr: "İpucu: Tek tuşla başlatıp bitirmek isterseniz ikisine aynı kısayolu atayabilirsiniz.",
            de: "Tipp: Weise Start & Stopp denselben Kurzbefehl zu, um ihn als Umschalter zu nutzen.",
            fr: "Astuce : Attribuez le même raccourci à Démarrer et Arrêter pour basculer d'une seule touche.",
            es: "Consejo: Asigna el mismo atajo a Iniciar y Detener si prefieres una sola tecla."
        )
    }
    public static var settingsPressKeys: String {
        pick(en: "Press keys… (Esc)", tr: "Tuşlara basın… (Esc)", de: "Tasten drücken… (Esc)", fr: "Appuyez… (Échap)", es: "Pulsa teclas… (Esc)")
    }
    public static var settingsReset: String {
        pick(en: "Reset", tr: "Sıfırla", de: "Zurücksetzen", fr: "Réinit.", es: "Restablecer")
    }
    public static var settingsScreenshotsSection: String {
        pick(en: "Screenshots", tr: "Ekran Görüntüleri", de: "Bildschirmfotos", fr: "Captures d'écran", es: "Capturas de pantalla")
    }
    public static var settingsVideoSection: String {
        pick(en: "Screen Recording (Video)", tr: "Ekran Videosu", de: "Bildschirmaufnahme (Video)", fr: "Enregistrement vidéo", es: "Grabación de vídeo")
    }
    public static var settingsSaveFolderScreenshots: String {
        pick(en: "Screenshots Folder", tr: "Görsel Kayıt Klasörü", de: "Ordner für Screenshots", fr: "Dossier des captures", es: "Carpeta de capturas")
    }
    public static var settingsSaveFolderVideos: String {
        pick(en: "Videos Folder", tr: "Video Kayıt Klasörü", de: "Ordner für Videos", fr: "Dossier des vidéos", es: "Carpeta de vídeos")
    }
    public static var settingsChooseFolder: String {
        pick(en: "Choose…", tr: "Değiştir…", de: "Wählen…", fr: "Choisir…", es: "Elegir…")
    }
    public static var settingsSelectFolderPrompt: String {
        pick(en: "Select Folder", tr: "Klasörü Seç", de: "Ordner wählen", fr: "Choisir ce dossier", es: "Seleccionar carpeta")
    }
    public static var settingsVideoQuality: String {
        pick(en: "Video Quality", tr: "Video Kalitesi", de: "Videoqualität", fr: "Qualité vidéo", es: "Calidad de vídeo")
    }
    public static var settingsFrameRate: String {
        pick(en: "Frame Rate", tr: "Kare Hızı (FPS)", de: "Bildrate (FPS)", fr: "Fréquence d'images", es: "Fotogramas (FPS)")
    }
    public static var settingsRecordSystemAudio: String {
        pick(en: "Capture system audio (playing videos & apps)", tr: "Sistem sesini kaydet (oynatılan videolar ve uygulamalar)", de: "Systemaudio aufnehmen (Videos & Apps)", fr: "Enregistrer l'audio système (vidéos et apps)", es: "Grabar audio del sistema (vídeos y apps)")
    }
    public static var settingsRecordMicrophone: String {
        pick(en: "Capture microphone (built-in or external)", tr: "Mikrofon sesini kaydet (dahili veya harici)", de: "Mikrofon aufnehmen (intern oder extern)", fr: "Enregistrer le microphone (interne ou externe)", es: "Grabar micrófono (interno o externo)")
    }
    public static var settingsMicrophoneInput: String {
        pick(en: "Microphone Input", tr: "Mikrofon Girişi", de: "Mikrofon-Eingang", fr: "Entrée micro", es: "Entrada de micrófono")
    }
    public static var settingsMicrophoneAuto: String {
        pick(en: "Automatic (External Mic First)", tr: "Otomatik (Harici Mikrofon Öncelikli)", de: "Automatisch (Externes Mikro zuerst)", fr: "Automatique (Micro externe prioritaire)", es: "Automático (Micrófono externo primero)")
    }
    public static var settingsAutoDuckSystemAudio: String {
        pick(en: "Lower screen audio into background while speaking", tr: "Konuşurken ekran/video sesini arka plana kıs (ses önceliği)", de: "Bildschirmton beim Sprechen leiser stellen", fr: "Baisser le son de l'écran en arrière-plan quand vous parlez", es: "Bajar el sonido de pantalla al fondo mientras hablas")
    }
    public static var settingsMacMicModeLabel: String {
        pick(en: "macOS Mic Mode", tr: "macOS Mikrofon Modu", de: "macOS-Mikrofonmodus", fr: "Mode micro macOS", es: "Modo de micrófono macOS")
    }
    public static var settingsMacMicModeChange: String {
        pick(en: "Control Center…", tr: "Değiştir…", de: "Ändern…", fr: "Modifier…", es: "Cambiar…")
    }
    public static func macMicModeName(_ mode: MacMicrophoneMode) -> String {
        switch mode {
        case .standard:
            return pick(en: "Standard", tr: "Standart", de: "Standard", fr: "Standard", es: "Estándar")
        case .voiceIsolation:
            return pick(en: "Voice Isolation (Active)", tr: "Ses İzolasyonu (Aktif)", de: "Stimmisolation (Aktiv)", fr: "Isolement de la voix (Actif)", es: "Aislamiento de voz (Activo)")
        case .wideSpectrum:
            return pick(en: "Wide Spectrum", tr: "Geniş Spektrum", de: "Breites Spektrum", fr: "Large spectre", es: "Espectro amplio")
        }
    }
    public static var settingsMacMicModeHint: String {
        pick(
            en: "CrispShot automatically follows your macOS Voice Isolation / Wide Spectrum / Standard setting without double-processing.",
            tr: "CrispShot, macOS Ses İzolasyonu / Geniş Spektrum / Standart ayarına otomatik uyum sağlar; çift işleme yapmaz.",
            de: "CrispShot passt sich automatisch an deinen macOS-Mikrofonmodus an (ohne Doppelverarbeitung).",
            fr: "CrispShot s'adapte automatiquement à votre mode micro macOS sans double traitement.",
            es: "CrispShot se adapta automáticamente al modo de micrófono de macOS sin doble procesamiento."
        )
    }
    public static var settingsVideoPrivacySection: String {
        pick(en: "Video Privacy (Notifications & Hidden Apps)", tr: "Video Gizliliği (Bildirimler ve Gizlenen Uygulamalar)", de: "Video-Privatsphäre (Mitteilungen & Apps)", fr: "Confidentialité vidéo (Notifications & Apps)", es: "Privacidad de vídeo (Notificaciones y Apps)")
    }
    public static var settingsHideAllNotifications: String {
        pick(en: "Hide all macOS notification banners from recorded videos", tr: "Tüm macOS bildirimlerini ekran videosunda gizle", de: "Alle macOS-Mitteilungen im Video ausblenden", fr: "Masquer toutes les notifications macOS dans la vidéo", es: "Ocultar todas las notificaciones de macOS en el vídeo")
    }
    public static var settingsHiddenAppsTitle: String {
        pick(en: "Hide specific apps (windows, call popups & overlays) from video:", tr: "Belirli uygulamaları (pencereler, arama/mesaj pop-up'ları) videoda gizle:", de: "Bestimmte Apps komplett im Video ausblenden:", fr: "Masquer certaines apps (fenêtres et pop-ups) dans la vidéo :", es: "Ocultar apps específicas (ventanas y alertas) en el vídeo:")
    }
    public static var settingsVideoPrivacyNote: String {
        pick(
            en: "CrispShot's own alerts, border, and controls are always excluded from video. Note: macOS renders all system notification banners in one system layer, so hiding notifications hides all banners; selected apps below also hide their own windows & custom popups.",
            tr: "CrispShot'ın kendi bildirimleri, çerçevesi ve kontrolleri videoda asla görünmez. Not: macOS tüm sistem bildirim şeritlerini tek katmanda çizdiği için bildirim gizleme tüm şeritleri gizler; aşağıda seçtiğiniz uygulamaların kendi pencereleri ve açılır uyarıları da videodan tamamen çıkarılır.",
            de: "CrispShot-eigene Hinweise sind im Video immer unsichtbar. Hinweis: macOS zeichnet alle Systembanner gemeinsam; ausgewählte Apps blenden zusätzlich eigene Fenster & Pop-ups aus.",
            fr: "Les alertes et contrôles de CrispShot sont toujours exclus de la vidéo. Les apps cochées ci-dessous masquent aussi leurs fenêtres et pop-ups.",
            es: "Las alertas y controles de CrispShot nunca aparecen en el vídeo. Las apps marcadas también ocultan sus ventanas y avisos."
        )
    }
    public static var settingsAddHiddenApp: String {
        pick(en: "Add App…", tr: "Uygulama Ekle…", de: "App hinzufügen…", fr: "Ajouter une app…", es: "Añadir app…")
    }
    public static var settingsMicPermissionMissing: String {
        pick(
            en: "Microphone access denied — recording will continue without mic audio until allowed in System Settings → Privacy & Security → Microphone.",
            tr: "Mikrofon izni kapalı — Sistem Ayarları → Gizlilik ve Güvenlik → Mikrofon altından izin verilene kadar kayıt mikrofonsuz devam eder.",
            de: "Mikrofonzugriff verweigert — Aufnahme läuft ohne Mikrofon, bis in den Systemeinstellungen erlaubt.",
            fr: "Accès au micro refusé — l'enregistrement continue sans micro jusqu'à autorisation dans Réglages Système.",
            es: "Acceso al micrófono denegado — la grabación continuará sin micrófono hasta permitirlo en Ajustes."
        )
    }
    public static var settingsRecordCursor: String {
        pick(en: "Show mouse cursor in video recordings", tr: "Videolarda fare imlecini göster", de: "Mauszeiger im Video anzeigen", fr: "Afficher le curseur dans la vidéo", es: "Mostrar cursor en vídeos")
    }
    public static var settingsCopyVideoAfterStop: String {
        pick(en: "Copy saved video file to clipboard automatically (⌘V to share)", tr: "Kaydedilen videoyu otomatik panoya kopyala (⌘V ile paylaş)", de: "Gesichertes Video automatisch kopieren (⌘V zum Teilen)", fr: "Copier automatiquement la vidéo enregistrée (⌘V)", es: "Copiar el vídeo guardado al portapapeles automáticamente (⌘V)")
    }
    public static var settingsMaxVideoDrawings: String {
        pick(en: "Max Simultaneous Video Drawings", tr: "Videoda Aynı Anda Maks. Çizim", de: "Max. gleichzeitige Video-Zeichnungen", fr: "Max. de dessins simultanés en vidéo", es: "Máx. de dibujos simultáneos en vídeo")
    }
    public static func maxDrawingsOptionLabel(_ count: Int) -> String {
        if count <= 0 {
            return pick(en: "Unlimited", tr: "Sınırsız", de: "Unbegrenzt", fr: "Illimité", es: "Ilimitado")
        }
        if count == 1 {
            return pick(en: "1 (Auto-replace previous)", tr: "1 (Yeni çizince önceki silinir)", de: "1 (Ersetzt vorherige)", fr: "1 (Remplace le précédent)", es: "1 (Reemplaza el anterior)")
        }
        return "\(count)"
    }
    public static var settingsEscRecorderHint: String {
        pick(
            en: "Video drawing shortcuts are active only while recording. (Use modifier+key like ⌥Z, ⌘⌫, ⌥⎋, or F1–F15; Delete/Backspace also works alone.)",
            tr: "Video çizim kısayolları yalnızca kayıt sırasında aktiftir. (⌥Z, ⌘⌫, ⌥⎋ veya F1–F15 kullanabilirsiniz; ⌫ Backspace tek başına da atanabilir.)",
            de: "Video-Zeichenkürzel sind nur während der Aufnahme aktiv (z. B. ⌥Z, ⌘⌫, ⌥⎋, F1–F15 oder ⌫).",
            fr: "Actifs uniquement pendant l'enregistrement (ex. ⌥Z, ⌘⌫, ⌥⎋, F1–F15 ou ⌫).",
            es: "Activos solo durante la grabación (ej. ⌥Z, ⌘⌫, ⌥⎋, F1–F15 o ⌫)."
        )
    }
    public static var settingsGeneralSection: String {
        pick(en: "General & Language", tr: "Genel & Dil", de: "Allgemein & Sprache", fr: "Général & Langue", es: "General e idioma")
    }
    public static var settingsLanguageLabel: String {
        pick(en: "Interface Language", tr: "Uygulama Dili", de: "Sprache", fr: "Langue de l'interface", es: "Idioma de la interfaz")
    }
    public static var settingsPlaySound: String {
        pick(en: "Play sound feedback on copy & save", tr: "Kopyalama ve kaydetmede ses çal", de: "Töne beim Kopieren & Sichern", fr: "Sons lors de la copie et l'enregistrement", es: "Sonidos al copiar y guardar")
    }
    public static var settingsShowMagnifier: String {
        pick(en: "Show pixel magnifier loupe while selecting", tr: "Seçim sırasında piksel büyütecini göster", de: "Pixellupe beim Auswählen anzeigen", fr: "Afficher la loupe de pixels", es: "Mostrar lupa de píxeles al seleccionar")
    }
    public static var settingsShowCursorScreenshot: String {
        pick(en: "Include mouse cursor in screenshots", tr: "Ekran görüntülerinde fare imlecini göster", de: "Mauszeiger in Screenshots einbeziehen", fr: "Inclure le curseur dans les captures", es: "Incluir cursor en capturas")
    }
    public static var settingsLaunchAtLogin: String {
        pick(en: "Launch CrispShot at login", tr: "macOS açıldığında otomatik başlat", de: "Bei der Anmeldung automatisch starten", fr: "Ouvrir CrispShot au démarrage", es: "Abrir CrispShot al iniciar sesión")
    }
    public static var settingsPermissionSection: String {
        pick(en: "Privacy Permission", tr: "Gizlilik İzni", de: "Datenschutz", fr: "Confidentialité", es: "Privacidad")
    }
    public static var settingsPermissionGranted: String {
        pick(en: "Screen Recording permission granted", tr: "Ekran Kaydı izni aktif", de: "Bildschirmaufnahme erlaubt", fr: "Autorisation d'enregistrement active", es: "Permiso de grabación activo")
    }
    public static var settingsPermissionMissing: String {
        pick(en: "Screen Recording permission required", tr: "Ekran Kaydı izni gerekli", de: "Bildschirmaufnahme erforderlich", fr: "Autorisation d'enregistrement requise", es: "Se requiere permiso de grabación")
    }
    public static var settingsRefresh: String {
        pick(en: "Refresh", tr: "Yenile", de: "Aktualisieren", fr: "Actualiser", es: "Actualizar")
    }
}
