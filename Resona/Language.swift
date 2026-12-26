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
Share Dot|مشاركة Dot|Partager Dot|分享 Dot|Compartir Dot|Compartilhar Dot|Dot teilen|Dot を共有
Export failed|تعذّر التصدير|Échec de l’export|导出失败|Error al exportar|Falha ao exportar|Export fehlgeschlagen|書き出しに失敗しました
Characters|الشخصيات|Personnages|角色|Personajes|Personagens|Figuren|キャラクター
Photo|صورة|Photo|照片|Foto|Foto|Foto|写真
Samples|عينات الصوت|Échantillons|样本|Muestras|Amostras|Proben|サンプル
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
Discover|اكتشف|Découvrez|发现|Descubre|Descubra|Entdecke|見つけよう
your voice|صوتك|votre voix|你的声音|tu voz|sua voz|deine Stimme|あなたの声を
in every detail.|بكل تفاصيله.|dans chaque détail.|聆听每个细节|en cada detalle.|em cada detalhe.|in jedem Detail.|細部まで鮮明に
in a new light.|بطريقة جديدة.|autrement.|感受全新音色|de otra forma.|de um novo jeito.|ganz neu.|新しい響きで
More|المزيد|Plus|更多|Más|Mais|Mehr|その他
What will you create today?|ماذا تريد أن تصنع اليوم؟|Que créer aujourd’hui ?|今天想创作什么？|¿Qué vas a crear hoy?|O que vai criar hoje?|Was möchtest du gestalten?|今日は何を作りますか？
Your voice, new possibilities.|صوتك، بإمكانات جديدة.|Votre voix, de nouvelles possibilités.|你的声音，更多可能。|Tu voz, nuevas posibilidades.|Sua voz, novas possibilidades.|Deine Stimme, neue Möglichkeiten.|声に、新しい可能性を。
Skip|تخطّي|Passer|跳过|Omitir|Pular|Überspringen|スキップ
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
Done|تم|Terminé|完成|Listo|Pronto|Fertig|完了
Search|بحث|Rechercher|搜索|Buscar|Buscar|Suche|検索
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
Replay intro|إعادة المقدمة|Revoir l’intro|重新播放开场|Repetir intro|Rever introdução|Intro wiederholen|イントロを再生
"""
        var result = [String:[String]]()
        for line in table.split(separator:"\n") {
            let parts = line.split(separator:"|").map(String.init)
            if parts.count == allCases.count { result[parts[0]] = parts }
        }
        return result
    }()
}
