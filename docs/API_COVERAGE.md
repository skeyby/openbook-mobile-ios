# Copertura del contratto REST

[Progetto](../README.md) · [Architettura](ARCHITECTURE.md) · [Guida allo sviluppo (EN)](DEVELOPMENT.md)

La fonte autorevole è il documento OpenAPI upstream. La revisione verificata dal client, con hash del contenuto ed elenco delle operazioni, è conservata in [api-baseline.json](api-baseline.json). Per confrontarla con una specifica aggiornata usare `Scripts/check_api.py`, passando `--spec` se necessario.

Le API restano sperimentali; verificare che l’istanza scelta le esponga.

Il visualizzatore di post e commenti mostra i dati di scatto disponibili in `mediaExif` su richiesta. Ignora campi sconosciuti, vuoti o non validi. In pubblicazione non invia valori espliciti in `NewPostAttachment.mediaExif`. Il file allegato può contenere metadati che il server può estrarre secondo le impostazioni di condivisione dell’account.

Le richieste includono `Accept-Language` con la lingua dell’app. Le risposte possono indicare la lingua scelta tramite `Content-Language` e distinguere le rappresentazioni con `Vary: Authorization, Accept-Language`. Il client accetta anche risposte prive di questi header.

## Funzionalità dell’app

Tutti i percorsi REST sotto `/rest/v1`; OAuth e discovery alla radice.

| Operazioni | Copertura |
| --- | --- |
| POST /oauth/register, POST /oauth/token | Registrazione client pubblico, Authorization Code/PKCE, rinnovo serializzato |
| GET /instance | Limiti numerici di upload, nome nella home e dati dell’istanza in Impostazioni (descrizione, icona, regolamento, privacy, profilo di contatto ed email se disponibili) |
| GET /me | Identità autenticata e presentazione del proprio profilo |
| POST /me/delete/code | Invio esplicito senza corpo. Il 204 conferma solo l’invio del codice, valido dieci minuti con lo stesso Bearer. Massimo due richieste in dieci minuti. |
| POST /me/delete | Conferma con il solo campo JSON `confirmationCode`, stringa di otto cifre ASCII. Massimo cinque tentativi in dieci minuti. Solo il 204 conferma l’eliminazione. |
| GET /me/notifications e /me/notifications/unread-count | Lista paginata e contatore delle notifiche non lette |
| PATCH /me/notifications e /me/notifications/{notificationId} | Segna tutte o una notifica come letta con `notificationRead: true`, confermato da `204` |
| GET /me/conversations | Elenco paginato, anteprima e indicatore di messaggi non letti |
| GET e PATCH /conversations/{conversationId} | Dettaglio, permesso di invio e conferma di lettura personale |
| GET e POST /conversations/{conversationId}/messages | Storico bidirezionale, testo e condivisione di post, profili e hashtag |
| POST /persons/{personId}/messages | Primo invio di testo o condivisione a una persona, anche dalla ricerca destinatario |
| GET /me/posts | Solo post propri pubblicati, paginazione per pubblicazione e after |
| GET /persons/{personId} | Profilo navigabile da autore, risultati di ricerca, relazioni e richieste ricevute |
| GET /search | Ricerca unificata di profili e hashtag, senza paginazione |
| GET /persons/{personId}/followers e /following | Liste con scroll infinito e cursore personId |
| GET/PUT/DELETE /persons/{personId}/follow | Stato in uscita none/pending/accepted, segui e annullamento |
| GET /me/follow-requests | Richieste ricevute dal solo account autenticato, scroll infinito |
| PATCH/DELETE /me/follow-requests/{personId} | Approvazione con followStatus=accepted o rifiuto; solo 204 conferma |
| GET /posts, GET /persons/{personId}/posts | Timeline/Mondo e post/condivisioni degli altri profili; Link validati per la sorgente |
| GET /hashtags/{tag} | Dettaglio e seguito locale, anche senza post |
| GET/PUT/DELETE /hashtags/{tag}/follow | Stato, seguito immediato e annullamento |
| GET /me/hashtags | Hashtag seguiti in ordine alfabetico con `Link` |
| GET /hashtags/trending | Classifica dell’istanza con conteggio di utilizzi |
| GET /hashtags/{tag}/posts | Feed per hashtag da post, commenti e biografie, con paginazione per pubblicazione e `after` |
| GET /me/collections e /persons/{personId}/collections | Collezioni proprie e del profilo, con appartenenza quando si passa un post o un profilo al selettore |
| GET /collections/{collectionId}, /posts e /persons | Dettaglio, profili con stato del follow e feed dei post |
| POST /collections e PATCH /collections/{collectionId} | Creazione con primo elemento opzionale, modifica di descrizione e visibilità |
| PUT/DELETE /collections/{collectionId}/posts/{postId} e /persons/{personId} | Aggiunta e rimozione della singola voce, confermate con `204` |
| GET /posts/{postId} | Dettaglio e rilettura di reazioni/conteggi |
| GET /posts/{postId}/comments | Tutti i livelli di risposta, ordine asc, thread annidati, scroll infinito e Link validato |
| GET /me/blocks | Blocchi in uscita, paginati tramite Link con cursore UUID. La prima pagina verifica la disponibilità sulla singola istanza. |
| GET /persons/{personId}/block | Stato nelle due direzioni sul profilo e nella conversazione. |
| PUT /persons/{personId}/block | Blocco senza corpo, con rimozione dei follow e delle richieste reciproche. |
| DELETE /persons/{personId}/block | Sblocco senza ripristinare i follow. Rimane valido un eventuale blocco ricevuto. |
| POST /posts/{postId}/reports | Segnalazione alla moderazione locale del post originale, anche se rilanciato |
| POST /posts/{postId}/comments/{commentId}/reports | Segnalazione di un commento al post indicato, comprese le risposte |
| POST /posts/{postId}/comments | Testo e parent opzionale, senza upload o audience separata |
| GET /posts/{postId}/comments/{commentId} | Rilettura autorevole prima della modifica |
| PATCH /posts/{postId}/comments/{commentId} | Solo testo del proprio commento, preservando allegati e parent |
| DELETE /posts/{postId}/comments/{commentId} | Cancellazione propria confermata solo con 204; risposte conservate |
| POST /posts, PATCH/DELETE /posts/{postId} | Creazione JSON o multipart con generatore e località opzionale, modifica basilare e cancellazione dei propri post |
| GET /postPublication/{postPublicationId} | Monitoraggio owner-only della pubblicazione differita, senza avviare elaborazioni |
| DELETE /postPublication/{postPublicationId} | Annullamento di invii pending/failed con conferma; solo 204 è successo |
| PUT/DELETE /posts/{postId}/like e /announce | Like e rilanci manuali, stato condiviso con i dettagli |

## Limiti e possibilità future

- GET `/.well-known/oauth-authorization-server` è documentato ma non viene interrogato: il client usa i percorsi OAuth documentati dell’istanza. L’eventuale discovery richiede una validazione dedicata delle destinazioni prima di trasmettere credenziali.
- ETag/If-None-Match non usati: le letture chiedono rappresentazioni complete senza cache privata persistente. Retry-After non avvia attese o tentativi automatici.
- Il contratto non espone modifica profilo, gestione di richieste rivolte a comunità o rimozione di follower già accettati. DELETE di una richiesta non è un comando per rimuovere un follower.
- I nuovi post supportano foto, video e audio su iOS e macOS. Il contratto non espone upload nei commenti, modifica degli allegati o sondaggi. I post possono contenere risorse non ancora rappresentate dal modello; gli errori server restano autorevoli.
- I test automatici usano trasporto simulato. Il successo dei test non dimostra il funzionamento su una particolare istanza: seguire la [guida di verifica](VALIDATION.md) per il collaudo interattivo.

## Notifiche

La campanella compare dopo un conteggio valido. Le istanze precedenti continuano a mostrare la home anche se il conteggio manca. Il controllo si ripete ogni 60 secondi mentre l’app è attiva e il server espone l’endpoint. Aggiornare la home o tornare in primo piano permette di rilevare un upgrade. La lista parte con `limit=20` e segue il `Link rel="next"` validando origine, percorso e l’UUID `after` dell’ultima notifica. Un cursore scaduto (`422`) permette di ripartire dalla prima pagina. Aprire la lista conserva lo stato di lettura. Il contatore viene riletto dopo una scrittura confermata, senza ripetere scritture fallite.

Il client mostra il messaggio in testo semplice fornito dal server. Le destinazioni note aprono post, profili, commenti o messaggi nella rispettiva conversazione. Una voce priva di destinazione si può comunque segnare come letta. Lo stato fa parte della sessione corrente.

## Feed hashtag

GET `/hashtags/{tag}/posts` usa il nome canonico minuscolo senza `#` e richiede Bearer con scope `api`. Restituisce un array diretto dei post visibili già noti all’istanza in ordine di pubblicazione decrescente, con `postId` a parità di data. Il client chiede 20 post per pagina. Segue il `Link` originale dopo aver validato origine, tag, ordine, `after` e l’eventuale limite. Il contratto ammette `after`, `limit`, `sort` e `direction`. Il client termina su pagina vuota o cursore ripetuto. Un `422` sulla continuazione consente di ricaricare dall’inizio. Un array vuoto su `200` è un feed vuoto. Il `404` segnala un feed non disponibile. Se il seguito del tag è supportato, la testata consente comunque di seguirlo.

### Seguito e scoperta degli hashtag

GET /hashtags/{tag} restituisce il nome canonico e `followStatus`. Per il tag letterale trending il client usa `/hashtags/%23trending`. Se il dettaglio manca, GET /hashtags/{tag}/follow distingue un tag valido sconosciuto o un server con i soli endpoint di seguito da un server privo della funzionalità. PUT senza corpo accetta 200/201 con stato accepted, DELETE senza corpo richiede 204. Il seguito è una preferenza locale e il server include i post pubblici pertinenti nella timeline. GET /me/hashtags usa `limit=20`, `sort=hashtagName`, `direction=asc`. Il client valida il Link rispetto all’origine, ai parametri e al nome canonico dell’ultima voce. GET /hashtags/trending restituisce fino a 100 tag in ordine di utilizzi, senza paginazione. Il conteggio opzionale include post ed eventi nel periodo configurato dall’istanza.

## Ricerca

GET /search richiede Bearer con scope `api`. La ricerca libera invia `q` e mostra le sezioni `profiles` e `hashtags` restituite. Un termine che inizia con `#` invia anche `type=hashtag` e mostra solo i tag. Se un server precedente rifiuta il solo parametro `type` con 422, la sezione hashtag risulta indisponibile e può essere verificata nuovamente su richiesta. Gli errori riferiti al termine restano errori di validazione. Una sezione assente segnala una funzionalità non esposta e un array vuoto indica zero corrispondenze. La risoluzione delle menzioni usa ancora `type=profile`. L’istanza determina soglia minima e limite per sezione. Il client mostra la prima pagina e ignora le sezioni aggiuntive `posts` e `hasMore`. L’interfaccia distingue errori di validazione, accesso, limiti e guasti temporanei. Il client non richiede continuazioni né usa richieste condizionali per la ricerca.

I suggerimenti omettono `resolve`. Confermando `utente@dominio` o `@utente@dominio` nella ricerca generale o nella scelta del destinatario (`type=profile`), il client invia `resolve=true` senza `after`. L’istanza può contattare il server remoto e restituire in `profiles` il solo profilo esatto, anche se sconosciuto o non elencato. Le istanze che ignorano il parametro mantengono la ricerca locale.

Toccando una menzione completa in un post, commento o biografia, il client cerca l’handle e richiede una corrispondenza esatta di nome utente e dominio, senza distinzione tra maiuscole e minuscole. La corrispondenza deve identificare un solo UUID, usato poi per caricare il profilo tramite `GET /persons/{personId}`. La ricerca opera sui profili visibili e conosciuti dall’istanza.

## Collezioni

Le liste partono con `limit=20` e continuano con il `Link rel="next"` restituito dal server. Il client verifica origine, percorso, UUID `after` dell’ultima voce e filtro del selettore prima di riutilizzare il Link. La pagina vuota, l’assenza del Link o il riferimento ripetuto fermano la lettura. Un `422` offre una ripartenza dalla prima pagina.

Il selettore usa `collectionContainsItem` per la spunta di ogni collezione. Il segnalibro del post usa `postBookmarked`, opzionale nel client per le istanze precedenti. Dopo una rimozione confermata, il client rilegge il post per verificare se è ancora salvato in altre collezioni. Se l'esito della scrittura è incerto, il selettore permette di rileggere sia le collezioni sia il segnalibro senza ripetere la scrittura. Il nome si imposta in creazione. Il proprietario può modificare la descrizione, azzerarla con `null` e cambiare la visibilità. La raccolta nuova parte privata.

## Segnalazioni

Entrambe le operazioni richiedono un account attivo, Bearer con scope api e un contenuto altrui accessibile fuori dalle conversazioni private. Il server applica un limite condiviso di 10 richieste al minuto per account. Il corpo JSON contiene `reason` (spam, harassment, hate, illegal o other) ed eventualmente `details` (massimo 1000 caratteri). Solo 204 conferma la ricezione, anche in caso di duplicato. Il server conserva la prima segnalazione.

Un 404 può indicare sia un contenuto non disponibile sia un’istanza precedente. Come per 405 e 501, il modulo segnala l’indisponibilità locale e conserva il testo. Nessuna esclusione globale delle segnalazioni e nessun reinvio automatico.

Quando il server restituisce `commentHidden: true`, la riga conserva il nome e il testo sostitutivi in chiaro e la posizione delle risposte. Sono esclusi profilo, azioni, allegati e rendering Markdown. Il campo è opzionale sulle istanze precedenti.

## Commenti ed email verificata

Il modello Comment include post radice, parent nullable, autore, testo, date, lingua, emoji, allegati, contatori e interazione di like. La lista comprende risposte di ogni livello; i genitori mancanti non implicano che le risposte vadano nascoste. Le conversazioni federate possono essere parziali. Il cursore after deve restare pubblicato nello stesso post: 422 richiede un riavvio, senza ricostruire il cursore. page/cursor/afterAt non sono ammessi.

Letture e scritture richiedono l’account attivo e accesso al post. Conversazioni private escluse, creazione su post direct non supportata. Scritture di modifica/cancellazione riservate ai propri commenti locali; nessun privilegio aggiuntivo per amministratori. Le risposte 201/200 confermano la persistenza locale, non la consegna federata. GET condizionali non usati: nessuna cache privata persistente o If-None-Match senza una rappresentazione conservata.

ProblemDetails.code è opzionale. Il client riconosce emailVerificationRequired su 403 e mantiene la bozza, sia per POST /posts sia per POST /posts/{postId}/comments. Dopo la conferma email resta utilizzabile lo stesso Bearer. Il requisito non viene esteso a letture, follow, like/rilanci o modifica/cancellazione commenti.

I contatori e commentLiked sono leggibili, ma non ci sono operazioni per cambiare il like di un commento. Nessun pulsante di like azionabile viene inventato.

Il supporto ai commenti viene verificato tramite GET prima di esporre le azioni. Istanze precedenti che rispondono 405/501, oppure 404 con post ancora leggibile, ricevono un messaggio di indisponibilità e nessun comando di creazione/risposta. Il controllo è locale al dettaglio, recuperabile con refresh e distinto da errori temporanei o accesso negato; non assume che un singolo 404 significhi incompatibilità di tutta l’istanza.

## Conversazioni

Le conversazioni usano personStatus di PersonReference quando presente. Per deleted si conserva l’ID per identificare la chat, si oscurano nome originale, indirizzo e avatar e si disabilita l’invio. Gli altri stati, anche assenti o futuri, rispettano conversationCanSend.

## Creazione dei post e pubblicazioni differite

POST /posts accetta postQuotedPostId in JSON e multipart insieme al testo o agli allegati. L’originale deve essere pubblico o non in elenco e fuori dalle comunità private. La verifica definitiva spetta al server. Un 422 mantiene la bozza. Post può includere postQuotedPost per un solo livello, omesso se non visibile. I server precedenti possono ignorare il campo in scrittura.

POST /posts supporta `postCW` e `postCWText` in JSON e multipart. Con l’avviso spento entrambi sono omessi. Il motivo è facoltativo e limitato a 255 caratteri dopo la rimozione degli spazi esterni. PATCH /posts/{postId} invia solo i campi modificati. Una stringa vuota rimuove il motivo, mentre `postCW: false` disabilita l’avviso manuale. Vale lo stato restituito dall’istanza, inclusi eventuali avvisi automatici.

POST /posts include `postGenerator` sia in JSON sia nella parte `post` del multipart. I campi sono `name` (OpenBook Mobile), `platform` (iOS o macOS) e `version` (versione breve del bundle, se disponibile). La versione può essere federata tramite ActivityPub ed è esclusa dalle risposte REST. Il generatore è dichiarato dal client e non certifica l’identità. Le modifiche successive non lo inviano.

Con il consenso dell’utente, POST /posts invia `postAttributes.postLocation` con `locationLatitude` e `locationLongitude` numeriche sia in JSON sia nel JSON del multipart. L’istanza associa la città vicina, se disponibile. Con lo switch spento il client omette `postAttributes`. Se un server precedente rifiuta il campo, la bozza resta disponibile e l’utente può disattivare la località e riprovare.

POST /posts accetta JSON solo testuale senza postAttachments, oppure multipart/form-data: parte post JSON senza filename e parti file riferite una volta ciascuna tramite NewPostAttachment.filePart. L’ordine dell’array determina la presentazione. mediaAltText è opzionale/nullable e limitato a 1000 caratteri; l’app permette una descrizione per file. Testo esattamente vuoto ammesso solo con allegati, soli spazi sempre rifiutati. GET /instance espone instanceUploadLimits: maxAttachmentsPerPost, maxAttachmentBytes, maxVideoAttachmentBytes e maxRequestBytes. Il client verifica quantità, limite per tipo e dimensione multipart completa prima dell’invio. Valori assenti o non validi significano zero allegati; maxVideoAttachmentBytes null disabilita i video, maxRequestBytes null non impone un tetto totale dichiarato. Il server resta autorevole per formati, durata e limiti infrastrutturali inferiori.

201 conferma pubblicazione locale; 202 conferma solo ricezione dell’intero invio per elaborazione differita. PostPublication espone id distinto dal post, stato pending/processing/failed/published e postId nullable. Location validato per origine e percorso; mai usato liberamente come destinazione Bearer. Uno stato 202 illeggibile resta accettato e non genera reinvio. Il client può recuperare l’id da una Location sicura; senza riferimento affidabile invita a controllare la timeline.

GET dello stato non avvia/riprova l’elaborazione. Monitoraggio solo in foreground; errori fermano il polling fino a retry esplicito. DELETE è disponibile solo per pending/failed; processing restituisce 409, published/assente/altrui restituisce 404. Nessun retry di scrittura, privilegio staff o equivalenza con DELETE del post. I record terminali sono soggetti alla retention del server (sette giorni predefiniti), senza cancellare il post finale. 404 durante il monitoraggio non dimostra annullamento o pubblicazione riusciti.
