import SwiftUI

enum Language: String, CaseIterable {
    case en, ar, fr, zh, es, pt, de, ja
    static var system: Self {
        let code = Locale.preferredLanguages.first?.prefix(2) ?? "en"
        return Self(rawValue:String(code)) ?? .en
    }
    static var chosen: Self {
        Self(rawValue:UserDefaults.standard.string(forKey:"ResonaLanguage") ?? "") ?? .system
    }
    var arabic: Bool { self == .ar }
    var name: String { ["English","العربية","Français","简体中文","Español","Português","Deutsch","日本語"][column] }
    var column: Int { Self.allCases.firstIndex(of:self) ?? 0 }
    func text(_ key:String) -> String { Self.rows[key]?[column] ?? key }

    static let rows: [String:[String]] = {
        let table = """
Customize Resona|تخصيص Resona|Personnaliser Resona|自定 Resona|Personalizar Resona|Personalizar Resona|Resona anpassen|Resonaをカスタマイズ
ComfyUI Studio|استوديو ComfyUI|Studio ComfyUI|ComfyUI 工作室|Estudio ComfyUI|Estúdio ComfyUI|ComfyUI-Studio|ComfyUIスタジオ
Dubbing Studio|استوديو الدبلجة|Studio de doublage|配音工作室|Estudio de doblaje|Estúdio de dublagem|Synchronstudio|吹替スタジオ
Music Studio|استوديو الموسيقى|Studio musical|音乐工作室|Estudio musical|Estúdio musical|Musikstudio|音楽スタジオ
Audio|الصوت|Audio|音频|Audio|Áudio|Audio|オーディオ
Export and sharing|التصدير والمشاركة|Export et partage|导出与共享|Exportar y compartir|Exportar e compartilhar|Export und Teilen|書き出しと共有
Account|الحساب|Compte|账户|Cuenta|Conta|Konto|アカウント
Recording|تسجيل|Enregistrement|录音|Grabación|Gravação|Aufnahme|録音
Sample|عيّنة|Extrait|样本|Muestra|Amostra|Probe|サンプル
Waveform|الموجة الصوتية|Forme d’onde|波形|Forma de onda|Forma de onda|Wellenform|波形
Graphite|غرافيت|Graphite|石墨|Grafito|Grafite|Graphit|グラファイト
Jade|يشم|Jade|翡翠|Jade|Jade|Jade|翡翠
Slate|أزرق رمادي|Ardoise|蓝灰|Pizarra|Ardósia|Schiefer|スレート
Haptic strength|قوة اللمس|Intensité haptique|触感强度|Intensidad táctil|Intensidade tátil|Haptikstärke|触覚の強さ
Sign in with Google|تسجيل الدخول باستخدام Google|Se connecter avec Google|使用 Google 登录|Iniciar sesión con Google|Entrar com o Google|Mit Google anmelden|Google でログイン
Sign out|تسجيل الخروج|Se déconnecter|退出登录|Cerrar sesión|Sair|Abmelden|ログアウト
Sign out?|تسجيل الخروج من Resona؟|Se déconnecter de Resona ?|退出 Resona？|¿Salir de Resona?|Sair do Resona?|Bei Resona abmelden?|Resonaからログアウトしますか？
Sign-out failed|تعذّر تسجيل الخروج|Échec de déconnexion|退出失败|No se pudo salir|Falha ao sair|Abmeldung fehlgeschlagen|ログアウトできません
Recordings and voices remain accessible locally on this device.|ستبقى التسجيلات والأصوات على هذا الجهاز ومتاحة في الوضع المحلي.|Les voix et enregistrements restent disponibles sur cet appareil.|录音和声音仍可在本机使用。|Los audios y voces seguirán disponibles en este dispositivo.|Os áudios e vozes continuarão disponíveis neste dispositivo.|Aufnahmen und Stimmen bleiben lokal verfügbar.|録音と音声はこの端末で引き続き利用できます。
Sign-in failed|تعذّر تسجيل الدخول|Échec de connexion|登录失败|Error de acceso|Erro ao entrar|Anmeldung fehlgeschlagen|ログインできません
Check your connection and the Google iOS configuration, then try again.|تحقّق من اتصال الإنترنت وإعداد تطبيق iOS في Google ثم أعد المحاولة.|Vérifiez Internet et la configuration Google iOS.|检查网络和 Google iOS 设置。|Revisa la conexión y la configuración de Google para iOS.|Confira a rede e a configuração Google iOS.|Internet und Google-Einstellungen für iOS prüfen.|接続とGoogleのiOS設定を確認してください。
Configure Google|إعداد Google|Configurer Google|配置 Google|Configurar Google|Configurar Google|Google einrichten|Googleを設定
Use the Google file for this bundle ID.|تعذّر اعتماد الملف. اختر ملف Google الخاص بمعرّف الحزمة المعروض أعلاه.|Utilisez le fichier Google de cet identifiant d’app.|请使用此应用标识对应的 Google 文件。|Usa el archivo de Google para este identificador.|Use o arquivo do Google deste identificador.|Verwende die Google-Datei für diese Bundle-ID.|このバンドルID用のGoogleファイルを使用してください。
This build needs the Google iOS client ID for this app. You can also get started without an account.|هذه النسخة تحتاج إلى معرّف عميل Google من نوع iOS أُنشئ لهذا التطبيق. يمكنك استخدام «ابدأ الآن» دون حساب.|Cette version nécessite un identifiant client Google iOS pour cette app. Vous pouvez aussi continuer sans compte.|此版本需要应用的 Google iOS 客户端 ID，也可免登录使用。|Esta versión necesita el ID de cliente de Google para iOS. También puedes continuar sin cuenta.|Esta versão requer o ID de cliente Google iOS. Você pode continuar sem conta.|Dieser Build benötigt die Google iOS-Client-ID dieser App. Die App funktioniert auch ohne Konto.|このビルドにはアプリのGoogle iOSクライアントIDが必要です。アカウントなしでも利用できます。
Use only the public ID for this app. Never enter a password or client secret.|ألصق المعرّف العام لهذا التطبيق فقط. لا تدخل كلمة مرور أو سرّ عميل.|Utilisez uniquement l’identifiant public de cette app. Aucun secret ni mot de passe.|只输入应用的公开 ID，切勿输入密码或密钥。|Usa solo el ID público de esta app. No introduzcas contraseñas ni secretos.|Use apenas o ID público do app. Não digite senhas nem segredos.|Nur die öffentliche ID dieser App eingeben. Kein Passwort oder Secret.|このアプリの公開IDのみ。パスワードやシークレットは入力しないでください。
Remove from tools|إزالة من الأدوات|Retirer des outils|从工具移除|Quitar de herramientas|Remover das ferramentas|Aus Werkzeugen entfernen|ツールから削除
Restore tools|استعادة الأدوات|Restaurer les outils|恢复工具|Restaurar herramientas|Restaurar ferramentas|Werkzeuge wiederherstellen|ツールを復元
Share Dot|مشاركة Dot|Partager Dot|分享 Dot|Compartir Dot|Compartilhar Dot|Dot teilen|Dot を共有
Export failed|تعذّر التصدير|Échec de l’export|导出失败|Error al exportar|Falha ao exportar|Export fehlgeschlagen|書き出しに失敗しました
Characters|الشخصيات|Personnages|角色|Personajes|Personagens|Figuren|キャラクター
Photo|صورة|Photo|照片|Foto|Foto|Foto|写真
Samples|عينات الصوت|Échantillons|样本|Muestras|Amostras|Proben|サンプル
Choose audio|اختيار الصوت|Choisir un son|选择音频|Elegir audio|Escolher áudio|Audio wählen|音声を選択
Browse files|تصفّح الملفات|Parcourir les fichiers|浏览文件|Explorar archivos|Explorar arquivos|Dateien durchsuchen|ファイルを選択
Record now|تسجيل الآن|Enregistrer|立即录制|Grabar ahora|Gravar agora|Jetzt aufnehmen|今すぐ録音
Select audio or video|اختر ملفًا صوتيًا أو فيديو|Sélectionnez un son ou une vidéo|选择音频或视频|Selecciona audio o vídeo|Selecione áudio ou vídeo|Audio oder Video auswählen|音声またはビデオを選択
Playback position|موضع التشغيل|Position de lecture|播放位置|Posición de reproducción|Posição da reprodução|Wiedergabeposition|再生位置
Pause|إيقاف مؤقت|Pause|暂停|Pausa|Pausar|Pause|一時停止
Pin to tab bar|تثبيت في شريط التبويب|Épingler à la barre|固定到标签栏|Fijar en la barra|Fixar na barra|Anheften|タブに固定
Unpin|إلغاء التثبيت|Désépingler|取消固定|Desfijar|Desafixar|Lösen|固定解除
Pin hint|اضغط مطوّلًا على أداة لتثبيتها في الشريط السفلي.|Maintenez un outil pour l’épingler en bas.|长按工具可将其固定到底栏。|Mantén pulsada una herramienta para fijarla abajo.|Mantenha uma ferramenta pressionada para fixá-la na barra.|Zum Anheften ein Werkzeug gedrückt halten.|ツールを長押しして下部に固定できます。
Recording saved|حُفظ التسجيل|Enregistrement sauvegardé|录音已保存|Grabación guardada|Gravação salva|Aufnahme gespeichert|録音を保存しました
Importing audio|جارٍ استيراد الصوت|Importation du son|正在导入音频|Importando audio|Importando áudio|Audioimport|音声を読み込み中
Imported|تم الاستيراد|Importé|已导入|Importado|Importado|Importiert|読み込み済み
Import stopped|توقّف الاستيراد|Importation arrêtée|导入已停止|Importación detenida|Importação interrompida|Import gestoppt|読み込み停止
Converted files|ملفات أُعيد ترميزها|Fichiers convertis|已转码文件|Archivos convertidos|Arquivos convertidos|Konvertierte Dateien|変換されたファイル
First 5 minutes used|يُستخدم أول خمس دقائق|Les cinq premières minutes sont utilisées|使用前五分钟|Se usan los primeros cinco minutos|São usados os primeiros cinco minutos|Erste fünf Minuten werden verwendet|最初の5分を使用
Playback only|للتشغيل فقط|Lecture seule|仅播放|Solo reproducción|Somente reprodução|Nur Wiedergabe|再生のみ
Clear|إلغاء التحديد|Effacer|清除|Borrar|Limpar|Löschen|クリア
Appearance and language|المظهر واللغة|Apparence et langue|外观和语言|Aspecto e idioma|Aparência e idioma|Darstellung und Sprache|外観と言語
Call audio|الصوت في المكالمات|Audio des appels|通话音频|Audio en llamadas|Áudio em chamadas|Anrufton|通話音声
Live output|مخرج البث المباشر|Sortie en direct|实时输出|Salida en directo|Saída ao vivo|Live-Ausgabe|ライブ出力
Routing|التوجيه|Routage|音频路由|Salida|Rota|Ausgang|出力先
Voice library|مكتبة الأصوات|Voix|声音库|Biblioteca de voces|Biblioteca de vozes|Stimmenbibliothek|声のライブラリ
Local add-ons|إضافات محلية|Modules locaux|本地扩展|Complementos locales|Extras locais|Lokale Module|ローカル機能
Import X-VC parts|استيراد أجزاء X-VC|Importer les parties X-VC|导入 X-VC 分卷|Importar partes X-VC|Importar partes X-VC|X-VC-Teile laden|X-VC を読み込む
Cancel|إلغاء|Annuler|取消|Cancelar|Cancelar|Abbrechen|キャンセル
Save|حفظ|Enregistrer|保存|Guardar|Salvar|Speichern|保存
Delete|حذف|Supprimer|删除|Eliminar|Excluir|Löschen|削除
Rename|إعادة التسمية|Renommer|重命名|Renombrar|Renomear|Umbenennen|名前を変更
Home|الرئيسية|Accueil|主页|Inicio|Início|Start|ホーム
Your voice.|صوتك.|Votre voix.|你的声音。|Tu voz.|Sua voz.|Deine Stimme.|あなたの声。
Your videos.|فيديوهاتك.|Vos vidéos.|你的视频。|Tus vídeos.|Seus vídeos.|Deine Videos.|あなたの動画。
Dub in your language.|دبلجها بلغتك.|Doublez dans votre langue.|用你的语言配音。|Dobla en tu idioma.|Duble no seu idioma.|In deiner Sprache vertont.|自分の言葉で吹き替え。
On your device.|على جهازك.|Sur votre appareil.|在你的设备上。|En tu dispositivo.|No seu dispositivo.|Auf deinem Gerät.|すべてデバイス上で。
Discover|اكتشف|Découvrez|发现|Descubre|Descubra|Entdecke|見つけよう
your voice|صوتك|votre voix|你的声音|tu voz|sua voz|deine Stimme|あなたの声を
in every detail.|بكل تفاصيله.|dans chaque détail.|聆听每个细节|en cada detalle.|em cada detalhe.|in jedem Detail.|細部まで鮮明に
in a new light.|بطريقة جديدة.|autrement.|感受全新音色|de otra forma.|de um novo jeito.|ganz neu.|新しい響きで
More|المزيد|Plus|更多|Más|Mais|Mehr|その他
What will you create today?|ماذا تريد أن تصنع اليوم؟|Que créer aujourd’hui ?|今天想创作什么？|¿Qué vas a crear hoy?|O que vai criar hoje?|Was möchtest du gestalten?|今日は何を作りますか？
Your voice, new possibilities.|صوتك، بإمكانات جديدة.|Votre voix, de nouvelles possibilités.|你的声音，更多可能。|Tu voz, nuevas posibilidades.|Sua voz, novas possibilidades.|Deine Stimme, neue Möglichkeiten.|声に、新しい可能性を。
Get started|ابدأ الآن|Commencer|开始|Empezar|Começar|Los geht’s|はじめる
Voice conversion|تحويل الصوت|Conversion vocale|声音转换|Conversión de voz|Conversão de voz|Stimme umwandeln|声の変換
Convert|تحويل الصوت|Convertir|转换|Convertir|Converter|Umwandeln|変換
Source audio|الصوت الأصلي|Audio source|原始音频|Audio original|Áudio original|Quellaudio|元の音声
Reference voice|الصوت المرجعي|Voix de référence|参考声音|Voz de referencia|Voz de referência|Referenzstimme|参照音声
Choose a reference|اختر صوتًا مرجعيًا|Choisir une voix|选择参考声音|Elegir voz|Escolher voz|Stimme wählen|声を選択
Use only voices you have permission to use.|استخدم فقط الأصوات التي تملك إذن استخدامها.|Utilisez uniquement des voix autorisées.|请仅使用已获授权的声音。|Usa solo voces autorizadas.|Use somente vozes autorizadas.|Nur autorisierte Stimmen verwenden.|許可された声のみ使用してください。
Voices|الأصوات|Voix|声音|Voces|Vozes|Stimmen|声
Recordings|التسجيلات|Enregistrements|录音|Grabaciones|Gravações|Aufnahmen|録音
Tools|الأدوات|Outils|工具|Herramientas|Ferramentas|Werkzeuge|ツール
Studio|الاستوديو|Studio|工作室|Estudio|Estúdio|Studio|スタジオ
Record|تسجيل|Enregistrer|录制|Grabar|Gravar|Aufnehmen|録音
Live|مباشر|Direct|实时|En vivo|Ao vivo|Live|ライブ
Import audio|استيراد ملف صوتي|Importer un son|导入音频|Importar audio|Importar áudio|Audio importieren|音声を読み込む
Import|استيراد|Importer|导入|Importar|Importar|Importieren|読み込む
Recent projects|المشاريع الأخيرة|Projets récents|最近项目|Proyectos recientes|Projetos recentes|Letzte Projekte|最近のプロジェクト
Settings|الإعدادات|Réglages|设置|Ajustes|Configurações|Einstellungen|設定
Language|اللغة|Langue|语言|Idioma|Idioma|Sprache|言語
Appearance|المظهر|Apparence|外观|Aspecto|Aparência|Darstellung|外観
Dark|داكن|Sombre|深色|Oscuro|Escuro|Dunkel|ダーク
Light|فاتح|Clair|浅色|Claro|Claro|Hell|ライト
System|النظام|Système|系统|Sistema|Sistema|System|システム
New|جديد|Nouveau|新建|Nuevo|Novo|Neu|新規
Processing|جارٍ التنفيذ|Traitement en cours|正在处理|Procesando|Processando|Verarbeitung|処理中
Stopped|توقفت العملية|Arrêté|已停止|Detenido|Interrompido|Angehalten|停止しました
Downloading|جارٍ التنزيل|Téléchargement|正在下载|Descargando|Baixando|Download läuft|ダウンロード中
Done|تم|Terminé|完成|Listo|Pronto|Fertig|完了
Models and processing|النماذج والمعالجة|Modèles et traitement|模型和处理|Modelos y procesamiento|Modelos e processamento|Modelle und Verarbeitung|モデルと処理
Haptics|الاستجابة اللمسية|Retour haptique|触感反馈|Respuesta háptica|Resposta tátil|Haptik|触覚
Images|الصور|Images|图像|Imágenes|Imagens|Bilder|画像
Local image generation|توليد الصور محليًا|Création locale d’images|本地图像生成|Imágenes locales|Imagens locais|Lokale Bilderstellung|端末内画像生成
Image model not included. Customize a Dot or use a photo in Voices.|نموذج الصور غير مضمّن حاليًا. خصّص Dot أو اختر صورة من الأصوات.|Modèle absent. Personnalisez un Dot ou ajoutez une photo dans Voix.|未包含图像模型。请在声音中自定义 Dot 或添加照片。|Sin modelo. Personaliza un Dot o añade una foto en Voces.|Sem modelo. Edite um Dot ou adicione uma foto em Vozes.|Kein Bildmodell. Unter Stimmen kannst du einen Dot oder ein Foto wählen.|画像モデルは未搭載です。声の画面で Dot や写真を選べます。
Text to speech|النص إلى صوت|Synthèse vocale|文本转语音|Texto a voz|Texto para fala|Sprachausgabe|読み上げ
Play|تشغيل|Lire|播放|Reproducir|Reproduzir|Abspielen|再生
Stop|إيقاف|Arrêter|停止|Detener|Parar|Stopp|停止
Voice icons|أيقونات الصوت|Icônes vocales|声音图标|Iconos de voz|Ícones de voz|Sprachsymbole|声のアイコン
Voice name|اسم الشخصية|Nom de la voix|声音名称|Nombre de voz|Nome da voz|Stimmname|声の名前
Install models|تثبيت النماذج|Installer les modèles|安装模型|Instalar modelos|Instalar modelos|Modelle installieren|モデルをインストール
Create voice|إنشاء صوت|Créer une voix|创建声音|Crear voz|Criar voz|Stimme erstellen|声を作成
"""
        var result = [String:[String]]()
        for line in table.split(separator:"\n") {
            let parts = line.split(separator:"|").map(String.init)
            if parts.count == allCases.count { result[parts[0]] = parts }
        }
        return result
    }()
}
