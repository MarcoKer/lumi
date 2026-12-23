# Lumi

[English](README.md) · **Deutsch**

iPhone-App für eure Govee-Lampen: Räume, Lampen aus mehreren Birnen, Szenen, Einschlaf-Timer, Widgets und Siri.
Jede Raumkarte ist ein kleines Zimmer, in dem ihr wach seid, solange Licht brennt. In der Raumansicht kann man die Figuren antippen.

## 1. Govee-API-Key holen

Govee-Home-App öffnen, in die Einstellungen gehen und „Apply for API Key“ ausfüllen. Den Key gibst du
später in Lumi ein. Er liegt dort im Schlüsselbund. Die Lampen müssen im WLAN und in deinem Govee-Konto sein,
Bluetooth allein reicht nicht.

## 2. Auf dein iPhone bringen

1. `Lumi.xcodeproj` in Xcode öffnen.
2. Xcode > Settings > Accounts: mit deiner Apple-ID anmelden.
3. Links das Projekt anklicken und unter „Signing & Capabilities“ bei **Lumi** und **LumiWidgets** dein Team wählen.
4. iPhone per Kabel anschließen, oben als Ziel wählen und auf Run drücken.
5. Beim ersten Mal verlangt das iPhone den Entwicklermodus (Einstellungen > Datenschutz & Sicherheit) und
   eventuell, dass du deinem Entwicklerprofil vertraust (Einstellungen > Allgemein > VPN & Geräteverwaltung).

Meldet Xcode, dass die Bundle-ID vergeben ist: `LUMI_BUNDLE_ID` in `project.yml` ändern und `xcodegen` ausführen.
Danach das Team neu wählen oder deine Team-ID fest bei `DEVELOPMENT_TEAM` eintragen.

Mit einer kostenlosen Apple-ID läuft die App 7 Tage, dann musst du sie aus Xcode neu installieren.
Mit dem Apple Developer Program (kostenpflichtig) hält sie ein Jahr und lässt sich über TestFlight verteilen.

## 3. Einrichten

1. API-Key eingeben. Jede Birne erscheint zuerst als eigene Lampe.
2. Einstellungen > Lampen: Lampe antippen und die übrigen Birnen derselben Leuchte dazunehmen.
   „Blinken“ zeigt dir, welche Birne welche ist.
3. Einstellungen > Räume: Räume anlegen und Lampen zuordnen.
4. Für schnelles Schalten zu Hause in der Govee-App bei jeder Lampe „LAN-Steuerung“ einschalten, dann in Lumi unter
   Einstellungen > Govee auf „Schnell im WLAN“ tippen. Lumi spricht diese Lampen direkt im WLAN an, sie folgen auch
   beim Ziehen am Regler. Alle anderen und alles von unterwegs läuft über die Govee-Cloud, das dauert etwas länger.

Lampen umbenennen: lange auf ihre Kachel drücken oder die Lampe öffnen und den Stift oben rechts antippen. In der Govee-App
bleibt der alte Name.

## Lampen und Steckdosen aus Apple Home

Alles, was schon in der Home-App von Apple hängt, kommt über Einstellungen > Lampen in die App: „Lampe aus Apple Home“ oder
„Steckdose aus Apple Home“. Lumi bekommt es nur mit eurer Erlaubnis. Auf dem zweiten iPhone klappt es, wenn die Person in
Apple Home zum selben Zuhause eingeladen ist.

**Lampen** (etwa Govee-Birnen H14C0 und H14C1, die per Matter in Apple Home sind) benutzt Lumi wie jede Govee-Lampe: an und aus,
Helligkeit, Farbe, Weißton, in Räumen, Stimmungen, Widget und Siri. Die Befehle gehen direkt an eure Home-Zentrale (Apple TV oder
HomePod), die Lampe reagiert sofort und folgt auch dem Regler. Schaltet jemand sie in der Home-App, per Siri oder am Schalter,
zeigt Lumi das binnen Sekunden, solange die App offen ist.

- **Verknüpfen statt doppelt:** Ist dieselbe Birne schon über Govee in Lumi, verknüpfe sie in der Liste mit ihrer Govee-Birne
  (Lumi schlägt sie am Namen oder Modell vor, mit „Blinken“ findest du die richtige). Dann schaltet und hört Lumi die Birne über
  Apple Home, und Govee bleibt für das, was nur Govee kann: Aufwachlicht und Einschlaf-Timer im Hintergrund, Abschnitte der
  Stehlampen, Effekte und das Widget. Antwortet Apple Home einmal nicht, springt Govee ein. Im Lampen-Editor lässt sich die
  Verknüpfung wieder lösen. Wer die Govee-Fassung lieber ganz loswerden will, nimmt „Bei Govee ausblenden“; unter Lampen >
  „Ausgeblendete Govee-Birnen“ kommt sie zurück.
- Heißen mehrere Lampen in Apple Home gleich („Govee Smart Bulb“), zählt Lumi die Leuchten durch, und „Blinken“ in der Liste
  zeigt, welche gemeint ist. Eigene Namen in der Home-App helfen Siri und dem zweiten iPhone, das Lampen am Namen wiederfindet;
  Lumi übernimmt Umbenennungen aus der Home-App.
- Einschlaf-Timer und Aufwachlicht lassen Lampen aus Apple Home aus: iOS schickt deren Befehle über die Govee-Cloud, wenn Lumi
  nicht läuft, und Apple Home erreicht nur die laufende App. Ist Lumi offen, gehen sie am Ende eines Timers trotzdem mit aus.
  Für Zeitpläne nimm die Automationen der Home-App.
- Govee-Effekte gibt es für sie nicht, Apple Home kennt keine.
- Im Widget schaltet Lumi Räume mit solchen Lampen über die App im Hintergrund, weil Apple HomeKit im Widget nicht zulässt.
  Die Taste im Kontrollzentrum schaltet dort nur die Govee-Lampen. Auf der Uhr fehlen sie.

**Widget live halten:** Ein Widget erfährt von Apple nichts über Siri- oder Home-Befehle und darf sich nur etwa alle zehn
Minuten selbst aktualisieren. Der Schalter Einstellungen > „Widget live halten (mehr Akku)“ hält Lumi im Hintergrund wach wie
eine Musik-App (stumme Tonspur) und fragt die Lampen bei Govee weiter ab, im WLAN alle 10 Sekunden, über die Cloud alle 3
Minuten; ändert sich etwas, wird das Widget sofort neu gezeichnet. Kostet grob 5 bis 10 Prozent Akku am Tag, pro iPhone.

**Szenen in Apple Home:** Einstellungen > „Stimmungen als Szenen in Apple Home“ legt für jeden Raum mit Lampen aus Apple Home die
Szenen „<Raum> Alltag“, „… Gemütlich“, „… Filmabend“, „… Romantisch“ und „… Nachtlicht“ sowie eure eigenen Stimmungen in der
Home-App an, mit denselben Werten je Lampe wie in Lumi, und hält sie aktuell. Siri versteht sie dann ohne „Lumi“ im Satz
(„Hey Siri, Wohnzimmer Filmabend“; jede Stimmung gibt es auch ohne Raum fürs ganze Zuhause, „Hey Siri, Essenszeit“), und Home-Automationen können sie schalten, etwa „Wenn der Fernseher angeht, nach
Sonnenuntergang: Wohnzimmer Filmabend“. Eine gleichnamige Szene in der Home-App übernimmt Lumi. Govee-Effekte und die Abschnitte
der Stehlampen gibt es in Home-Szenen nicht. Nur auf einem der beiden iPhones einschalten, sonst legen beide dieselben Szenen an.

**Automationen in Apple Home:** Einstellungen > „Automationen in Apple Home“ hinterlegt bei der Home-Zentrale, was ohne iPhone
laufen soll: „Filmabend, wenn der Fernseher angeht“ (Fernseher aus Apple Home wählen; gilt zwischen Sonnenuntergang und
Sonnenaufgang, stellt Filmabend im Wohnzimmer ein und schaltet Essbereich und Flur aus, weil Wohn- und Esszimmer oft ein Raum sind;
Schlafzimmer und Büro bleiben unberührt), „Nachtlicht, wenn der Fernseher ausgeht“ (von Sonnenuntergang bis 22 Uhr geht nur die
Deckenlampe im Wohnzimmer mit Alltagswerten an, ab 22 Uhr glimmen Deckenlampe und Flur warm mit 15 Prozent, der Rest dort
geht aus, tagsüber geht alles dort aus), „Alles aus, wenn alle gehen“ (Lampen aus Apple Home; Steckdosen
nur, wenn sie mit dem Raum schalten) und „Flur an, wenn jemand im Dunkeln kommt“ (warmes Licht mit 60 Prozent im Raum „Flur“).
Weggehen und Ankommen brauchen die Standortfreigabe aller Bewohner in der Home-App. In der Home-App stehen sie unter Automationen
als „Lumi Automation: …“. Die Kaffeemaschine vor dem Wecker ist die „Steckdose zum Wecken“ weiter unten.

**Steckdosen** (zum Beispiel Refoss oder Meross MSS210):

- „Mit dem Raum schalten“ ist anfangs aus. Erst eingeschaltet geht sie bei „Raum aus“ und „Alles aus“ mit aus.
- Einschlaf-Timer, Aufwachlicht und Herz lassen Steckdosen immer in Ruhe.
- Im Widget und auf der Uhr fehlen sie. Dafür gibt es das Widget der Home-App.

## 4. Zweites iPhone

App wie in Schritt 2 installieren. Dann auf dem ersten iPhone Einstellungen > „Einrichtung weitergeben“ und die Datei
per AirDrop schicken. Sie enthält den API-Key.

Damit spätere Änderungen an Räumen, Namen und Stimmungen auf beiden iPhones ankommen, gibt es den **gemeinsamen Ordner**:
In „Dateien“ unter iCloud Drive einen Ordner anlegen, ihn über „Teilen“ > „Zusammenarbeiten“ mit der anderen Person teilen
(„Änderungen erlauben“), dann in Lumi auf beiden iPhones Einstellungen > „Gemeinsamen Ordner wählen“. Lumi legt dort
`Lumi-Einrichtung.lumihome` ab, ohne API-Key. Ändert eine von euch etwas, übernimmt das andere iPhone es, sobald Lumi
dort offen ist. Ändern beide gleichzeitig, gilt die neuere Fassung. Das braucht keinen bezahlten Apple-Entwickler-Account,
weil Lumi nur den Ordner nutzt, den ihr selbst gewählt habt.

Was gerade leuchtet, kommt nicht aus dem Ordner, sondern von den Lampen selbst: Solange Lumi offen ist, fragt sie alle
paar Sekunden den Stand der Lampen im WLAN ab. Schaltet die andere Person etwas, gehen Regler und Farben hier nach zwei
bis drei Sekunden mit.

## Siri

| Satz | Wirkung |
| --- | --- |
| „Licht aus“, „Mach das Licht heller“, „Dimm das Licht“ | alle Lampen, die an sind, oder euer Standardraum |
| „Lumi, mach das Licht im Wohnzimmer dunkler“ | natürlicher Satz mit Lumi als Anrede |
| „Mach das Licht im Wohnzimmer rot“, „Licht Wohnzimmer aus“ | nur dieser Raum |
| „Licht Schlafzimmer dimmen“, „Dimm das Licht im Schlafzimmer“ | deutlich dunkler |
| „Licht Wohnzimmer auf 30 Prozent“ | 20, 30, 50 oder 100 Prozent, andere Werte über „Frag Lumi“ |
| „Licht Wohnzimmer um 5 Prozent höher“, „… niedriger“ | 5, 10 oder 20 Prozent, andere Werte über „Frag Lumi“ |
| „Licht Wohnzimmer gemütlich“, „Licht Wohnzimmer blau“ | Stimmung oder Farbe |
| „Lumi Wohnzimmer dimmen“ | dasselbe mit dem App-Namen |
| „Frag Lumi“, dann „Wohnzimmer bläulicher“ oder „an und wärmer“ | Farbe verschieben, verketten |
| „Lumi Filmabend“, „Lumi Schlafzimmer Nachtlicht“ | Szene, auch eigene per Namen |
| „Gute Nacht Lumi“ | alles aus |
| „Schick ein Herz mit Lumi“ | Lampe pulsiert rosa |
| „Frag Lumi“, dann „Wohnzimmer in 20 Minuten aus“ | Einschlaf-Timer |
| „Frag Lumi“, dann „Wohnzimmer rot und Küche aus“ | frei sprechen, auch mehrere Befehle |
| „Frag Lumi“, dann „alles aus außer Schlafzimmer“ | Ausnahmen |
| „Frag Lumi“, dann „was ist noch an?“ | Lumi antwortet |
| „Frag Lumi“, dann „Herbststimmung“ oder „wie am Strand“ | passende Farbe |

Apple verlangt den App-Namen im Satz. „Licht“ gilt für Siri als zweiter Name von Lumi, deshalb klingen die Sätze normal.
Sätze wie „Licht im Wohnzimmer dunkler“ nimmt Siri aber für Apple Home, sobald dort ein Zuhause eingerichtet ist, und Lumi
bekommt sie nie. Lass das „im“ weg („Licht Wohnzimmer dunkler“) oder sprich Lumi vorne an („Lumi, mach das Licht im
Wohnzimmer dunkler“). Ganz natürlich wird es erst, wenn die Lampen selbst in Apple Home sind, siehe unten.
Siri lernt pro App höchstens 1000 Sätze, deshalb kennt es direkt nur die häufigsten; alles andere versteht „Frag Lumi“.
Es muss aber ein eigenes Wort sein: „Licht im Wohnzimmer aus“ geht, „Wohnzimmerlicht aus“ erkennt Siri nicht als Lumi.
Versteht Lumi einen freien Satz nicht, fragt es Apples Sprachmodell auf dem iPhone (ab iOS 26, mit Apple Intelligence).

Ganz ohne „Licht“ und „Lumi“ („Hey Siri, Wohnzimmer rot“) gibt es zwei Wege:

- **Apple Home:** Lampen mit Matter in der Home-App hinzufügen. Den Code zeigt die Govee-App in den Einstellungen der Lampe
  unter „Matter“. Danach versteht Siri sie von selbst, und in Lumi nimmst du sie unter Lampen > „Lampe aus Apple Home“ auf,
  siehe oben.
- **Eigener Kurzbefehl:** in der Kurzbefehle-App die Aktion „Licht frei ansagen“ mit dem Satz „Wohnzimmer rot“ anlegen und den
  Kurzbefehl genauso nennen.

Heißt ein Raum in Apple Home genauso wie in Lumi, nimmt Siri Sätze mit diesem Raum selbst an. Dann entweder die Lampe dort
hinzufügen oder den Raum in der Home-App löschen, wenn er leer ist.

Fragt Siri, ob es Lumi oder Home nehmen soll, hilft der Name „Lumi“ im Satz. Festlegen kann eine App das nicht.

Was Siri an Lumi weitergegeben hat, steht im Govee-Protokoll in den Einstellungen.

## Szenen, Effekte und Timer

- **Stimmungen**: neun fertige. „Alltag“ ist im Wohnzimmer warm (2700 K) und im Büro neutral (4000 K). „Filmabend“ lässt die
  Deckenlampe aus und taucht die übrigen Lampen in gedimmtes Bernstein und Rotorange, kein Blau: Dunkel gewöhnte Augen vertragen
  warmes Licht am Rand des Blickfelds am besten. „Essenszeit“ ist warmes Weiß (2700 K) mit 70 Prozent, darunter sieht Essen am
  besten aus. Eine Stimmung schaltet alle Lampen im Raum, auch die, die gerade aus sind.
  **Alle Lampen Filmabend** leuchtet nur im Wohnbereich, alle anderen Räume gehen aus, dort ist ja niemand; **Alle Lampen
  Essenszeit** entsprechend nur im Essbereich und in der Küche.
  **Offener Raum:** Liegen Ess- und Wohnbereich im selben Zimmer, trägst du das unter Räume > „Im selben Zimmer wie“ ein. Dann
  geht beim Filmabend das Licht nebenan aus, und bei Essenszeit bleibt die Decke nebenan dunkel, während die übrigen Lampen dort
  warm glimmen (2700 K, 15 Prozent). Lange auf eine Stimmung drücken, dann „Lampen einzeln einstellen“: Jede Lampe im Raum
  bekommt „wie vorgesehen“, „aus“ oder ein eigenes Licht mit Farbe und Helligkeit. So bleibt beim Filmabend die Deckenlampe
  aus, während die Dekolampen leuchten. Das gilt auch, wenn Siri oder das Widget die Stimmung schaltet.
  Die Zeichnung des Raums zeigt die Stimmung mit: Beim Filmabend läuft der Fernseher, bei „Gemütlich“ hängt eine Lichterkette
  und Kerzen stehen im Fenster, bei „Romantisch“ steigen Herzen auf, bei „Sonnenuntergang“ färbt sich der Himmel, andere
  Stimmungen hängen als Bild mit ihrem Symbol an der Wand. Jeder weitere Wunsch an den Raum räumt das wieder weg.
- **Eigene Stimmungen**: „Eigene Stimmung“ fragt nach einem Namen wie „Essenszeit“, übernimmt das Licht von jetzt und öffnet
  dieselbe Liste: Welche Lampe geht an, in welcher Farbe, welche bleibt aus. Name und Symbol lassen sich dort ändern, Siri
  versteht den Namen („Lumi Essenszeit“). Steckdosen aus Apple Home können in einer Stimmung an- oder ausgehen, auch wenn
  sie bei „Raum aus“ sonst in Ruhe gelassen werden.
- **Govee-Effekte**: erscheinen in der Raumansicht, wenn Govee welche für eure Birnen meldet.
- **Einschlaf-Timer** (Mond oben rechts im Raum): wird in kleinen Schritten dunkler und wärmer und geht dann aus, auch bei
  gesperrtem iPhone. Schaltest du zwischendurch selbst, rechnet der Timer von da weiter. Beim nächsten Einschalten leuchtet die
  Lampe wieder wie vor dem Timer. Feste Zeiten
  oder „Eigene Dauer …“ ab 1 Minute. Der Countdown steht auf dem Sperrbildschirm und in der Dynamic Island, dort lässt er sich
  auch stoppen. iOS kann die Befehle ein paar Sekunden später senden. Wird Lumi im App-Umschalter weggewischt, fällt der Timer aus.
- **Aufwachlicht** (Einstellungen): wird vor der Weckzeit gleichmäßig hell, in warmem Gelb wie bei „Alltag“, bis zur
  eingestellten Helligkeit (Vorgabe 10 %). Eine Stehlampe mit einzeln schaltbaren Abschnitten (etwa Govee H6076) macht den
  Anfang allein und füllt sich langsam von unten nach oben, Abschnitt für Abschnitt in drei Stufen; die übrigen Leuchten
  kommen im letzten Teil dazu, Birne für Birne. Govee meldet oft mehr Abschnitte, als die Lampe hat (die H6076 meldet 15
  und hat 7), die echte Zahl trägst du unter Lampen ein. Schaltest du die Lampe selbst, endet es. Gleiche Technik wie
  beim Timer.
  **Steckdose zum Wecken**, gleich darunter: Eine Steckdose aus Apple Home, etwa die Kaffeemaschine, geht einige Minuten vor
  dem Wecken an und wahlweise wieder aus. Lumi hinterlegt den Zeitplan bei eurer Home-Zentrale (Apple TV oder HomePod), die
  ihn ohne iPhone ausführt. In der Home-App erscheint er unter Automationen als „Lumi: …“. Folgt das Aufwachlicht dem
  iPhone-Wecker, wandert die Zeit mit, sobald Lumi den neuen Wecker kennt.
  Die Weckzeit kann auch von deinem iPhone-Wecker kommen: „Wie iPhone-Wecker“ wählen und den Kurzbefehl nach der Anleitung
  in der App einrichten. Mit „Probelauf“ einmal ausprobieren; ein Tipp auf den laufenden Probelauf bricht ihn ab. Lumi plant bis
  zu drei Sonnenaufgänge voraus und erneuert den Plan, sobald du die App öffnest.
- **Herz senden** (Herz oben rechts oder „Schick ein Herz mit Lumi“): die gewählte Lampe pulsiert dreimal rosa und
  kehrt dann zu ihrem Licht zurück. Noch ein Herz verlängert das Pulsieren, jeder andere Befehl beendet es sofort.
  Klappt auch von unterwegs.
- **Feste Zeiten**, etwa morgens hell: Kurzbefehle-App > Automation > Tageszeit, dann die Aktion „Licht steuern“ wählen.

## Kleinigkeiten

Das Fenster zeigt Tag oder Nacht. Im Winter schneit es, im Dezember steht ein Weihnachtsbaum im Wohnzimmer, an Weihnachten
gibt es Mützen, im Herbst fallen Blätter, an Halloween steht ein Kürbis da. Am Valentinstag und an eurem Jahrestag hängen
Herzen im Zimmer. Haustier und Jahrestag stellt ihr unter Einstellungen > „Ihr zwei“ ein.

## Widgets

- **Räume**: jeder Raum ist eine Kachel mit seiner Zeichnung, ein Tipp schaltet ihn. Der Stern oben rechts auf der Kachel
  klappt die Stimmungen des Raums auf (eure eigenen zuerst, dann die fertigen); ein Tipp darauf schaltet sie nur in diesem Raum,
  danach zeigt das Widget wieder die Räume, spätestens nach 45 Sekunden von selbst. Langes Drücken geht in Widgets nicht,
  das öffnet immer das Menü von iOS. Klein zeigt vier Räume ohne Zeichnung, mittel vier, groß acht mit Zeichnung.
- **Ein Raum**: schalten und dimmen, in Mittel auch Weißton und Farben. Raum wählen: lange drücken > Widget bearbeiten.
- **Raum umschalten**: Taste fürs Kontrollzentrum, den Sperrbildschirm oder die Aktionstaste.

## Apple Watch

Lumi kommt mit der iPhone-App automatisch auf eine gekoppelte Uhr. Räume, Lampen und der Govee-Zugang werden vom iPhone
übertragen, sobald Lumi dort einmal geöffnet ist. Danach steuert die Uhr die Lampen selbst über die Govee-Cloud.

- Antippen eines Raums schaltet ihn, die drei Punkte öffnen Helligkeit, Farben und Szenen.
- Helligkeit: Ring antippen, dann die Digital Crown drehen.
- Herz und „Alles aus“ stehen ganz oben.

Zum ersten Installieren muss die Uhr einmal für Entwickler freigeschaltet werden: iPhone per Kabel an den Mac, Uhr entsperrt
in der Nähe, dann auf der Uhr Einstellungen > Datenschutz & Sicherheit > Entwicklermodus einschalten.

## Wenn etwas nicht reagiert

- „… ist offline“: Die Lampe hat kein WLAN. In der Govee-App muss ihr WLAN-Zeichen leuchten.
- Zwei WLANs, eins nur mit 5 GHz? Das iPhone darf im 5-GHz-WLAN bleiben, solange beide vom selben Router kommen und keins ein
  Gastnetz ist. Die Lampen selbst können nur 2,4 GHz.
- Einstellungen > Govee-Protokoll zeigt die letzten Befehle mit Dauer und Antwort, ohne API-Key.

## Entwicklung

Das Xcode-Projekt entsteht aus `project.yml` (`xcodegen`). `Shared` enthält Govee-Client, Datenmodell und Schaltlogik für App,
Widget und Siri, `App` die Oberfläche, `Widgets` die Widgets, `Watch` die Uhr-App, `Tests` die Tests.

Alle Befehle laufen durch `LightQueue`: pro Birne ist immer nur einer unterwegs, und der neueste gewinnt. `GoveeLAN` ist der
schnelle Weg im WLAN, `GoveeClient` die Cloud, `AppleHome` die Lampen und Steckdosen aus Apple Home (`HomeKitLight` rechnet
zwischen Lumis Befehlen und HomeKits Farbton, Sättigung und Mired um und hört über `HMAccessoryDelegate` mit). Aufwachlicht und
Einschlaf-Timer übergeben ihre Befehle vorab an iOS.

## Lizenz

[MIT](LICENSE)
