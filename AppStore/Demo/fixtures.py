"""Synthetic, localized responses for the simulator-only screenshot copy."""
import copy
import datetime
import json
from pathlib import Path


def fixture(n):
    return json.loads(Path('Tests/OpenBookCoreTests/Fixtures/' + n + '.json').read_text())


post = fixture('created-post')
comment = fixture('comment')
m = fixture('instance-configured')
m.pop('instanceIcon')

def date(minutes):
    instant = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=minutes)
    return instant.strftime('%Y-%m-%dT%H:%M:%SZ')


def data(o):
    return 'Data(#"' + json.dumps(o, ensure_ascii=False) + '"#.utf8)'


url = 'http://127.0.0.1:46873/'
posts = []
m['instanceName'] = 'OpenBook'
authors = [('Aino Laine', 'aino'), ('Leo Serra', 'leo'), ('Mia Nord', 'mia')]
for i, (name, handle) in enumerate(authors):
    q = copy.deepcopy(post)
    q['postId'] = q['postId'][:-1] + str(i + 5)
    q['postUri'] = 'https://social.example/posts/' + q['postId']
    q['postAuthor'].update(
        personId=q['postAuthor']['personId'][:-1] + str(i + 6),
        personName=name,
        personDomain='nord.example',
        personUsername=handle,
        personAvatar=url + str(i) + '.png',
    )
    q['postPublishedAt'] = q['postTimelineAt'] = date(12 + i * 19)
    q['postCounters'].update(postLikesCount=42 - 13 * i, postCommentsCount=8 - i, postAnnouncesCount=5 - i)
    if i == 0:
        q['postMyInteractions'].update(postLiked=True, postBookmarked=True)
        q['postAttachments'] = [dict(
            mediaId=q['postId'],
            mediaUrl=url + 'lake.png',
            mediaPreviewUrl=url + 'lake.png',
            mediaMimeType='image/png',
            mediaWidth=960,
            mediaHeight=840,
        )]
    posts.append(q)

posts[1]['postPublishedAt'] = date(36)
posts[1]['postCounters']['postCommentsCount'] = 4
comments = []
for i, (author, content, parent) in enumerate([
    (0, 'Che bello! È il sentiero dei mulini?', None),
    (1, 'Sì, poco dopo il ponte di legno 😊', 0),
    (0, 'Grazie, ci vado domenica!', 1),
    (2, 'Bellissimo anche al tramonto.', None),
]):
    c = copy.deepcopy(comment)
    c['commentId'] = comment['commentId'][:-1] + str(i + 4)
    c['commentUri'] = 'https://social.example/comments/' + c['commentId']
    c['commentPublishedAt'] = date(28 - i * 6)
    c['commentContent'] = content
    c['commentAuthor'] = posts[author]['postAuthor']
    c['commentPostId'] = posts[1]['postId']
    c['commentCounters']['commentLikesCount'] = [3, 2, 1, 0][i]
    if parent is not None:
        c['commentParentId'] = comments[parent]['commentId']
        comments[parent]['commentCounters']['commentRepliesCount'] = 1
    comments.append(c)

routes = []
for lang in range(3):

    def tr(*args):
        return args[lang]
    posts[0]['postContent'] = tr(
        'L’ultima luce sul lago. 🌅 #Finlandia',
        'Last light on the lake. 🌅 #Finland',
        'Illan viimeiset säteet. 🌅 #Suomi',
    )
    posts[1]['postContent'] = tr(
        'Una passeggiata lungo il fiume 🌿',
        'A walk along the river 🌿',
        'Kävelyllä jokirannassa 🌿',
    )
    posts[2]['postContent'] = tr('Ciao, #OpenBook!', 'Hello, #OpenBook!', 'Hei, #OpenBook!')
    for (j, c) in enumerate(comments):
        c['commentContent'] = tr(
            c['commentContent'],
            [
                'Beautiful! Is that the old mill trail?',
                'Yes, just past the wooden bridge 😊',
                'Thanks, I’ll go on Sunday!',
                'It’s lovely at sunset too.',
            ][j],
            [
                'Ihanaa! Onko tuo Myllypolku?',
                'On, heti puusillan jälkeen 😊',
                'Kiitos, käyn siellä sunnuntaina!',
                'Siellä on kaunista myös iltaisin.',
            ][j],
        )
    (aino, leo, mia) = [x['postAuthor'] for x in posts]
    me = dict(mia, personId=mia['personId'][:-1] + '3', personName='Mia Nord')

    def profile(u):
        q = fixture('person')
        q.update({k: u[k] for k in ['personId', 'personUsername', 'personDomain']})
        q.update(
            personFollowersCount=372,
            personFollowingCount=148,
            personUri='https://nord.example/users/' + u['personUsername'],
        )
        q['personProfile'].update(
            personName=u['personName'],
            personAvatar=u['personAvatar'],
            personCoverImage=url + 'lake.png',
            personFields=[],
            personSummary=tr(
                'Disegno i luoghi che attraverso. Vivo a Helsinki e torno sul lago ogni estate.\\n\\n#Illustrazione #Finlandia',
                'I draw the places I visit. I live in Helsinki and return to the lake every summer.\\n\\n#Illustration #Finland',
                'Piirrän paikkoja, joissa käyn. Asun Helsingissä ja palaan järvelle joka kesä.\\n\\n#Kuvitus #Suomi',
            ).replace('\\n', '\n'),
        )
        return q
    col = fixture('collection')
    col.update(
        collectionOwner=me,
        collectionName=tr('Viaggi al Nord', 'Northern journeys', 'Retkiä pohjoiseen'),
        collectionDescription=tr(
            'Luoghi e persone da ritrovare in estate.',
            'Places and people to revisit this summer.',
            'Paikkoja ja ihmisiä ensi kesän retkille.',
        ),
    )
    msg = fixture('message')
    lines = tr(
        [
            'Dove andiamo domenica?',
            'Guarda che luce sul lago!',
            'Che ne dici di un giro in barca?',
            'Ci sto! Porto la macchina fotografica 📷',
        ],
        [
            'Where should we go on Sunday?',
            'Look at the light on the lake!',
            'How about a boat ride?',
            'I’m in! I’ll bring my camera 📷',
        ],
        [
            'Minne mennään sunnuntaina?',
            'Katso miten valo osuu järveen!',
            'Lähdetäänkö veneilemään?',
            'Joo! Otan kameran mukaan 📷',
        ],
    )
    msgs = []
    for (j, line) in enumerate(lines):
        d = date(9 - j * 2)
        msgs.append(dict(
            msg,
            messageId=msg['messageId'][:-1] + str(6 + j),
            messageContent=line,
            messagePublishedAt=d,
            messageReceivedAt=d,
            messageAuthor=[leo, me, me, leo][j],
            messageShare=dict(shareType='post', postId=posts[0]['postId']) if j == 1 else None,
        ))
    conv = dict(
        conversationId=msg['messageConversationId'],
        conversationType='individual',
        conversationParticipants=[me, leo],
        conversationCanSend=True,
        conversationUnread=False,
        conversationLastReadMessageId=msgs[-1]['messageId'],
        conversationLastMessage=msgs[-1],
    )
    vals = {
        '/instance': m,
        '/me': profile(me),
        '/comments': comments,
        '/persons/' + aino['personId']: profile(aino),
        '/follow': fixture('follow-accepted'),
        '/collections': [],
        '/collections/' + col['collectionId']: col,
        '/persons': [dict(aino, followStatus='accepted'), dict(leo, followStatus='none')],
        '/messages': msgs,
        '/conversations/' + conv['conversationId']: conv,
        '/persons/' + aino['personId'] + '/posts': [posts[0]],
        '/notifications/unread-count': {'unreadCount': 0},
    }
    for po in posts:
        vals['/posts/' + po['postId']] = po
    body = '\n'.join(('if path.hasSuffix("' + k + '") { return ' + data(v) + ' }' for (k, v) in vals.items())) + '\nreturn ' + data(posts)
    routes.append('private func demo' + str(lang) + '(_ path:String)->Data {\n' + body + '\n}\n')
