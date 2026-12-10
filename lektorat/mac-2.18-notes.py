# Mac 2.18: Neuerungen aus 2.17 (am Mac nie erschienen) + 2.18 + Zeigerformen
import subprocess, os
M = 'fastlane/metadata-mac'
cursor = {
'de-DE':"Der Mauszeiger zeigt jetzt, was geht: eine Hand über Bildern, die du ziehen kannst, ein Fadenkreuz beim Zeichnen und bei der Lupe, ein Doppelpfeil beim Blättern im Film.",
'en-US':"The pointer now shows what you can do: a hand over frames you can drag, a crosshair for drawing and the loupe, a double arrow when scrubbing through a film.",
'en-GB':"The pointer now shows what you can do: a hand over frames you can drag, a crosshair for drawing and the loupe, a double arrow when scrubbing through a film.",
'fr-FR':"Le pointeur montre désormais ce qui est possible : une main sur les images à faire glisser, une croix pour dessiner et pour la loupe, une double flèche pour parcourir un film.",
'es-ES':"El puntero ahora muestra lo que puedes hacer: una mano sobre las imágenes que puedes arrastrar, una cruz para dibujar y con la lupa, una doble flecha al recorrer una película.",
'es-MX':"El puntero ahora muestra lo que puedes hacer: una mano sobre las imágenes que puedes arrastrar, una cruz para dibujar y con la lupa, una doble flecha al recorrer una película.",
'it':"Il puntatore ora mostra cosa puoi fare: una mano sui fotogrammi da trascinare, un mirino per disegnare e con la lente, una doppia freccia per scorrere un film.",
'nl-NL':"De aanwijzer laat nu zien wat kan: een hand boven beelden die je kunt slepen, een vizier bij tekenen en de loep, een dubbele pijl bij het doorbladeren van een film.",
'pt-BR':"O ponteiro agora mostra o que dá para fazer: uma mão sobre quadros que você pode arrastar, uma mira para desenhar e na lupa, uma seta dupla ao percorrer um filme.",
'pt-PT':"O ponteiro mostra agora o que podes fazer: uma mão sobre imagens que podes arrastar, uma mira para desenhar e na lupa, uma seta dupla ao percorrer um filme.",
'sv':"Pekaren visar nu vad du kan göra: en hand över bilder du kan dra, ett hårkors när du ritar och med luppen, en dubbelpil när du bläddrar i en film.",
'da':"Markøren viser nu, hvad du kan: en hånd over billeder, du kan trække, et sigtekorn ved tegning og luppen, en dobbeltpil når du bladrer i en film.",
'no':"Pekeren viser nå hva du kan gjøre: en hånd over bilder du kan dra, et trådkors når du tegner og med luppen, en dobbeltpil når du blar i en film.",
'fi':"Osoitin näyttää nyt, mitä voit tehdä: käsi raahattavien kuvien päällä, tähtäin piirtäessä ja suurennuslasissa, kaksoisnuoli elokuvaa selatessa.",
'pl':"Wskaźnik pokazuje teraz, co możesz zrobić: dłoń nad klatkami do przeciągania, celownik przy rysowaniu i lupie, podwójna strzałka przy przewijaniu filmu.",
'cs':"Ukazatel teď ukazuje, co jde: ruku nad snímky, které můžeš přetáhnout, zaměřovač při kreslení a u lupy, dvojitou šipku při procházení filmu.",
'hu':"A mutató most megmutatja, mit tehetsz: kéz a húzható képkockák fölött, célkereszt rajzoláskor és a nagyítónál, kettős nyíl a film léptetésekor.",
'ro':"Cursorul arată acum ce poți face: o mână peste cadrele pe care le poți trage, o cruce la desen și la lupă, o săgeată dublă când derulezi un film.",
'el':"Ο δείκτης δείχνει τώρα τι μπορείς να κάνεις: ένα χέρι πάνω σε καρέ που σέρνεις, ένα σταυρόνημα στη σχεδίαση και στον μεγεθυντικό φακό, ένα διπλό βέλος όταν περιηγείσαι σε μια ταινία.",
'tr':"İşaretçi artık ne yapabileceğini gösteriyor: sürüklenebilir karelerin üzerinde bir el, çizerken ve büyüteçte bir artı imi, filmde gezinirken çift ok.",
'ru':"Указатель теперь подсказывает, что можно сделать: рука над кадрами, которые можно перетащить, перекрестие при рисовании и с лупой, двойная стрелка при перемотке фильма.",
'uk':"Вказівник тепер підказує, що можна зробити: рука над кадрами, які можна перетягнути, перехрестя під час малювання та з лупою, подвійна стрілка під час перемотування фільму.",
'ja':"ポインタで操作がわかるようになりました。ドラッグできるコマの上では手、描画やルーペでは十字、映像を送るときは両矢印になります。",
'ko':"이제 포인터가 할 수 있는 동작을 보여 줍니다. 끌 수 있는 프레임 위에서는 손, 그리기와 돋보기에서는 십자선, 영상을 넘길 때는 양방향 화살표로 바뀝니다.",
'zh-Hans':"指针现在会提示可做的操作：在可拖动的画面上显示手形，绘制和放大镜时显示十字线，拖动浏览影片时显示双向箭头。",
'zh-Hant':"指標現在會提示可做的操作：在可拖移的畫面上顯示手形，繪圖和放大鏡時顯示十字線，拖動瀏覽影片時顯示雙向箭頭。",
'id':"Penunjuk kini memperlihatkan apa yang bisa dilakukan: tangan di atas bingkai yang bisa diseret, bidik silang saat menggambar dan di kaca pembesar, panah ganda saat menggulir film.",
'vi':"Con trỏ giờ cho thấy bạn có thể làm gì: bàn tay trên khung hình kéo được, dấu chữ thập khi vẽ và dùng kính lúp, mũi tên đôi khi tua qua phim.",
}
v217_new = {
'no':["Din første film: Ved første oppstart leder FrameFold deg gjennom seks bilder til en liten film. Sett noe i bildet, flytt det litt, hendene ut, ferdig.","Nytt i Hjelp: «Meld fra om et problem eller send en idé» åpner en e-post med versjon og enhet."],
'fi':["Ensimmäinen elokuvasi: ensimmäisellä käynnistyskerralla FrameFold opastaa sinut kuuden kuvan kautta pieneen elokuvaan. Laita jotain kuvaan, siirrä sitä vähän, kädet pois, valmis.","Uutta ohjeissa: ”Ilmoita ongelmasta tai lähetä idea” avaa sähköpostin, jossa on versio ja laite."],
'pt-PT':["O teu primeiro filme: no primeiro arranque, o FrameFold guia-te por seis imagens até um pequeno filme. Põe algo na imagem, mexe um pouco, mãos fora, pronto.","Novo na Ajuda: “Comunicar um problema ou enviar uma ideia” abre um e-mail com a versão e o dispositivo."],
'hu':["Az első filmed: első indításkor a FrameFold hat képkockán át elvezet egy kis filmig. Tegyél valamit a képbe, mozdítsd egy kicsit, kezeket ki, kész.","Új a Súgóban: a „Hiba bejelentése vagy ötlet küldése” e-mailt nyit a verzióval és az eszközzel."],
'ro':["Primul tău film: la prima pornire, FrameFold te ghidează prin șase cadre până la un mic film. Pune ceva în imagine, mută-l puțin, mâinile afară, gata.","Nou în Ajutor: „Raportează o problemă sau trimite o idee” deschide un e-mail cu versiunea și dispozitivul."],
'el':["Η πρώτη σου ταινία: στην πρώτη εκκίνηση, το FrameFold σε οδηγεί μέσα από έξι καρέ σε μια μικρή ταινία. Βάλε κάτι στο κάδρο, μετακίνησέ το λίγο, χέρια έξω, έτοιμο.","Νέο στη Βοήθεια: το «Αναφορά προβλήματος ή αποστολή ιδέας» ανοίγει ένα email με την έκδοση και τη συσκευή."],
'zh-Hant':["你的第一部影片：首次啟動時，FrameFold 會帶你用六格畫面完成一部小影片。放點東西到畫面裡，稍微移動，手拿開，完成。","「說明」新增「回報問題或寄送點子」，會開啟附上版本與裝置資訊的郵件。"],
'id':["Film pertamamu: saat pertama kali dibuka, FrameFold memandumu lewat enam bingkai menuju film pendek. Taruh sesuatu di gambar, geser sedikit, tangan keluar, selesai.","Baru di Bantuan: “Laporkan masalah atau kirim ide” membuka email berisi versi dan perangkat."],
'vi':["Bộ phim đầu tiên của bạn: lần mở đầu tiên, FrameFold dẫn bạn qua sáu khung hình để có một phim ngắn. Đặt vật gì đó vào khung, dịch một chút, rút tay ra, xong.","Mới trong Trợ giúp: “Báo lỗi hoặc gửi ý tưởng” mở một email kèm phiên bản và thiết bị."],
}
for loc in sorted(os.listdir(M)):
    p = f'{M}/{loc}/release_notes.txt'
    if not os.path.isfile(p): continue
    cur = open(p, encoding='utf-8').read().strip().splitlines()
    try:
        old = subprocess.run(['git','show',f'de7bb11:{p}'],capture_output=True,text=True,check=True).stdout.strip().splitlines()
    except subprocess.CalledProcessError:
        old = v217_new[loc]
    lines = old + cur + [cursor[loc]]
    txt = '\n'.join(l.strip() for l in lines if l.strip())
    assert len(txt) < 4000 and '—' not in txt and ' – ' not in txt, loc
    open(p,'w',encoding='utf-8').write(txt+'\n')
    print(loc, len(lines))
