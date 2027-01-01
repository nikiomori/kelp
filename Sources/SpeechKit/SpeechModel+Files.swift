/// The models' files as they are at the commits named here: name, size and SHA-256. Each is checked against them once
/// it is here, so a file that changed there is never used.
extension SpeechModel {
    /// github.com/dkaraush/tinyasr, library version 10.
    static let earsAt =
        "https://huggingface.co/TelegramMessenger/TinyASR/resolve/688bb321efd4609a4ff1378647faba0a6ce4e48e/models/"
    /// github.com/bgub/pokka: Pokka Mini 1.1.
    static let mouthAt =
        "https://huggingface.co/bgub/pokka/resolve/1d01f1defb43f71f35869675f0dd00be3a366ed1/pokka-mini-q8/"

    /// Which languages each of TinyASR's models knows.
    static let earLanguages: [String: [String]] = [
        "am": ["am"],
        "ar": ["ar"],
        "be": ["be"],
        "bg-sr-hr-bs-sl-mk": ["bg", "sr", "hr", "bs", "sl", "mk"],
        "bn": ["bn"],
        "el": ["el"],
        "en-es-it-pt": ["es", "it", "pt"],
        "en-ru-uk": ["en", "ru", "uk"],
        "fa": ["fa"],
        "fr-de": ["fr", "de"],
        "he": ["he"],
        "hi-mr-ur": ["hi", "mr", "ur"],
        "hu-fi-et": ["hu", "fi", "et"],
        "id-ms": ["id", "ms"],
        "ja": ["ja"],
        "ka-hy": ["ka", "hy"],
        "kk-ky": ["kk", "ky"],
        "ko": ["ko"],
        "lt-lv": ["lt", "lv"],
        "nl-sv-no-da-is-af": ["nl", "sv", "nb", "nn", "da", "is", "af"],
        "pl-cs-sk": ["pl", "cs", "sk"],
        "ro-sq": ["ro", "sq"],
        "th-lo": ["th", "lo"],
        "tr-az": ["tr", "az"],
        "uz": ["uz"],
        "vi": ["vi"],
        "yue": ["yue"],
        "zh": ["zh"]
    ]
    static let earFiles = """
        am.tzf.gz 36730123 51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827
        ar.tzf.gz 31288180 ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3
        be.tzf.gz 36771925 550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744
        bg-sr-hr-bs-sl-mk.tzf.gz 36792910 5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189
        bn.tzf.gz 35834382 acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791
        el.tzf.gz 35845004 d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361
        en-es-it-pt.tzf.gz 32201841 7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20
        en-ru-uk.tzf.gz 33400935 5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53
        fa.tzf.gz 35815690 88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f
        fr-de.tzf.gz 32274593 bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226
        he.tzf.gz 37799563 dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365
        hi-mr-ur.tzf.gz 31845582 e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed
        hu-fi-et.tzf.gz 37774766 1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353
        id-ms.tzf.gz 31307736 5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac
        ja.tzf.gz 38764152 a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7
        ka-hy.tzf.gz 36813389 28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b
        kk-ky.tzf.gz 37766858 9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12
        ko.tzf.gz 37771646 90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0
        lt-lv.tzf.gz 36807639 908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991
        nl-sv-no-da-is-af.tzf.gz 38278216 f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234
        pl-cs-sk.tzf.gz 31813763 66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd
        ro-sq.tzf.gz 36809390 3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91
        silero_vad.onnx.gz 1936861 4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13
        th-lo.tzf.gz 36804870 0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8
        tr-az.tzf.gz 31313496 8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78
        uz.tzf.gz 34192838 28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546
        vi.tzf.gz 36794068 57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe
        yue.tzf.gz 39728127 8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e
        zh.tzf.gz 37248428 533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59
        """
    static let mouthFiles = """
        assets/LICENSES.md 1729 d5898d84283c4c819a9fd378bc82f52bda6e7d1181421c2a082b26755b1969c5
        assets/READINGS-LICENSES.txt 2691 8b7ba498bd23943bc21c371ff73086cb40c43b8261a3012d3488975e7a368b53
        assets/en_gb.json.gz 1425942 d428710d59953a0025471750112ba8c60f2e9c355d6127cc3341d49097242a55
        assets/en_pos.bin.gz 1217674 bc01b62dbef62ebc5620f0b43671598dd4b2543bba663fc7e4ff4c46a21f5327
        assets/en_us.json.gz 1347651 321b89f9cb51f374bee52c06d29a12af8bace6319266568d37c61185163f99b0
        assets/fr_ipa.json.gz 1087353 48d90776a0cbcf27e947a4a48f24c73117ae3a2aba37d53ea1568740a9e3dae9
        assets/ru_stress.json.gz 2319790 c90d5eb5144d828b1ba92b423ead39d18c765eef3060e3345f5afb5688539901
        assets/zh_phrases.json.gz 1803247 b96fcd897a3e9c58260b51afbac017f6c9994fb1e1851205fc45f6a199a97837
        config.json 1687 315296e750449ce832c087687698a7d61ffd7b29407d9e45d9b91c1812931cdf
        frontend-pin.json 22034 a3079a793bba5eaf3c02d3e2b0283503d0d7a0dc83861bd37286e7e7d1cd40b1
        model.safetensors 151480484 67bc4bab4f51d418e4252bb4cdacfe4f68e52df6de38977519cc12731d7d869c
        tokenizer-v5.json 961201 631b948cc618319785a833f1d210b2d4c4278e7a2690cc0d559578e771036b46
        voices/ATTRIBUTION.md 7961 17b1ce618419fe2aa438b66138e4d65997b3bfd3c0bc01f5ea571c72f81e836a
        voices/presets/ar.safetensors 8624 7cd2e8bf1fd64ee7e47c80219743727228f167bb92a3137eaad19eb292c3b87d
        voices/presets/cs.safetensors 8600 5d13434450fb7aec5ecc6e247b5f42595e785e9e1e0914864de981dba593e779
        voices/presets/de.safetensors 8064 ae3b7cd063d6e46017d70959df4f44ddc490850fa3519c76105e3f3490f08949
        voices/presets/en-au-m.safetensors 8608 55945123010e36f855275dfdda94ac04ca15f609497daad2ef555a25b3fef396
        voices/presets/en-gb-f.safetensors 8608 a751f195ef83bce4785d766a00def0a60134a8dc4699115de21ad01098ae3497
        voices/presets/en-gb-m.safetensors 8608 4c4d727291d330dc415f79d0b247a0d00ca6677477eb75eb9fc30677f5159f1f
        voices/presets/en-gb-m2.safetensors 8608 151a3a720d9350896836b28ef1ecafd3e61956b8bc072d43d31fbe1b6c9925b1
        voices/presets/en-gb-m3.safetensors 6296 bf5104d9a2a7984f06797330b73848f049da648324b34b21afc5704e338b7d2c
        voices/presets/en-intl-f.safetensors 8608 46e70765937a0d45d8a5e59133f45fec5f53676e48c603828c97f83a7b5c13b8
        voices/presets/en-intl-m.safetensors 8616 2882f57827e82754390c290779cac03889acde3407a97132f44e582796eab0b5
        voices/presets/en-us-f.safetensors 8608 be449ded6dae9556589dde9accdc56328596982e68df619246ee73a526fd2989
        voices/presets/en-us-f2.safetensors 8616 b47676c4fb205cb32ae8b869f8787d30d54c2ded50cd62e2a0730eb6b257ab5a
        voices/presets/en-us-m.safetensors 7112 c6087d75fbc9541d9a7697be533c83bc1f32cb2960104d879ecab9a6cdc207f5
        voices/presets/en-us-m2.safetensors 8616 602350dde103ab48ba053445220bbbf92c23f1a3854cf4f312ee56c93b738247
        voices/presets/es-m.safetensors 8624 9ab9640f3fac9adf05f9907c8b01f0c81a928f1fac09db6e4378f669cabfc6f1
        voices/presets/es.safetensors 8624 287ce6401fcf41cd360a6396a89200ef327c99a036b8200f37f299bf1df0113c
        voices/presets/fa.safetensors 8568 a833a0831d6aead58444c5a7dd1129a2ea5dec3543ac988719a14bff5df32ee4
        voices/presets/fr.safetensors 8056 a58e1569d61615b6ee6ae48aa056803d665b25b8410e0bbcf7aaa403a100d006
        voices/presets/hi-m.safetensors 8584 e64ce90eedf07c4950ccc3dd25dc087e1619e18a4f05e0ba82c3fad12e0a6d56
        voices/presets/hi.safetensors 8592 143362e6ece2635639f54adcc57bd1920c9fe2497087d3bccb70d70b7a67762b
        voices/presets/it.safetensors 8616 679f524fe0769eb3428b3fc3ad2fe53ce3591c514bb44804a65a704597390140
        voices/presets/ja-f.safetensors 8616 5329c32d0710a25a4c457f90adb0cb001a443514fc9cad785f3f3724ceac2c0f
        voices/presets/ja.safetensors 8624 8f2c217fc7eee69649d3f1cc82cb0aa01ac18f4c01e96ca7f800b06b128bdce1
        voices/presets/ko-f.safetensors 7344 92e967f29a475d6794d9d37f1828f2fa189dc04b0da66957182defb7d3fd5459
        voices/presets/ko.safetensors 8616 25680205d3c3cdc4ff418db7b933719a036a5147e675441df437c59316688881
        voices/presets/pt.safetensors 8624 aa40e47ef166b881b024610d92178f53052787a0915748ae0533231f1c4d0fee
        voices/presets/ru-f.safetensors 8624 2f5ef3e780ac2237c9b8bbee7a078979db67bf267f956a0d16363f615a2fd3c6
        voices/presets/ru.safetensors 8616 dfd2c49b874690cab695c092841577facddf1063d36a2c009642852f34d17783
        voices/presets/uk.safetensors 8584 535c1d68a21f67aa22550fc5009871597b36f57b7b258ac15d2e036ee54f4099
        voices/presets/zh.safetensors 8584 ac9671f4f53fc58dc59d0d48b495043d9fea882678dc3a10547a15b78a501b2f
        voices/voices.json 19620 59790571d77d2a0755769f8ffa9c86dd56fbc0e2f5da89b153944ced31081058
        """
}
