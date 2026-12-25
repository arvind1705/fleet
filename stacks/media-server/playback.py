"""Keep one download slot during playback and two while idle. No media metadata leaves this process."""
import http.cookiejar
import json
import os
import signal
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

STOP = threading.Event()
STATUS = Path('/run/fleet-playback/status.json')
CLIENT = 'MediaBrowser Client="Fleet", Device="Devbox", DeviceId="fleet-playback", Version="1.0"'
HOST = os.getenv('LAN_IP') or '192.168.0.128'
JF = 'http://%s:%s' % (HOST, os.getenv('JELLYFIN_PORT') or 8096)
QB = 'http://%s:%s/api/v2/' % (HOST, os.getenv('QBT_WEBUI_PORT') or 8081)


class LocalOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def request(url, data=None, token=None):
    headers = {}
    if url.startswith(JF + '/'):
        headers['Authorization'] = CLIENT + (', Token="%s"' % token if token else '')
        headers['Content-Type'] = 'application/json'
        payload = json.dumps(data).encode() if data is not None else None
    else:
        headers['Referer'] = QB
        payload = urllib.parse.urlencode(data).encode() if data is not None else None
    req = urllib.request.Request(url, data=payload, headers=headers)
    with http.open(req, timeout=4) as response:
        return response.read()


http = urllib.request.build_opener(urllib.request.ProxyHandler({}), LocalOnly(),
                                   urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))


def playback(sessions):
    modes = set()
    for session in sessions:
        state = session.get('PlayState') or {}
        if not session.get('NowPlayingItem') or state.get('IsPaused'):
            continue
        transcode = session.get('TranscodingInfo') or {}
        if transcode.get('IsVideoDirect') is False:
            modes.add('Transcoding')
        elif transcode or state.get('PlayMethod') == 'DirectStream':
            modes.add('Remuxing')
        elif state.get('PlayMethod') == 'DirectPlay':
            modes.add('Direct play')
        else:
            modes.add('Playing')
    return next((m for m in ('Transcoding', 'Remuxing', 'Direct play', 'Playing') if m in modes), 'Idle')


def login():
    result = request(QB + 'auth/login', {'username': os.environ['MEDIA_USER'], 'password': os.environ['MEDIA_PASSWORD']})
    # v5.3 responds with 204. Verify the session with the preferences read below.
    if result.strip() not in (b'', b'Ok.'):
        raise ValueError('login failed')


def configure(slots):
    desired = {'queueing_enabled': True, 'max_active_downloads': slots}
    prefs = json.loads(request(QB + 'app/preferences'))
    if any(prefs.get(k) != v for k, v in desired.items()):
        request(QB + 'app/setPreferences', {'json': json.dumps(desired)})
        prefs = json.loads(request(QB + 'app/preferences'))
        if any(prefs.get(k) != v for k, v in desired.items()):
            raise ValueError('queue settings did not persist')


def downloads():
    torrents = json.loads(request(QB + 'torrents/info?filter=downloading'))
    speeds = [t['dlspeed'] for t in torrents if t['dlspeed'] > 0]
    return {'downloads': len(speeds), 'speed': sum(speeds)}


def main():
    token = slots = None
    checked = retry = 0
    connected = False
    while not STOP.is_set():
        try:
            if not token:
                auth = {'Username': os.environ['MEDIA_USER'], 'Pw': os.environ['MEDIA_PASSWORD']}
                token = json.loads(request(JF + '/Users/AuthenticateByName', auth))['AccessToken']
            sessions = json.loads(request(JF + '/Sessions', token=token))
            mode = playback(sessions)
            streams = sum(1 for session in sessions if session.get('NowPlayingItem')
                          and not (session.get('PlayState') or {}).get('IsPaused'))
            sample = {'mode': mode, 'streams': streams, 'time': int(time.time())}
            wanted = 2 if mode == 'Idle' else 1
            if time.monotonic() >= retry:
                try:
                    if not connected:
                        login()
                        connected = True
                    if wanted != slots or time.monotonic() - checked > 900:
                        configure(wanted)
                        slots, checked = wanted, time.monotonic()
                    sample['slots'] = slots
                    sample.update(downloads())
                except (OSError, ValueError, KeyError, TypeError) as exc:
                    denied = not connected or getattr(exc, 'code', 0) in (401, 403)
                    retry = time.monotonic() + (900 if isinstance(exc, ValueError) and not connected else 30)
                    if denied:
                        connected = False
                    print('Queue check unavailable:', type(exc).__name__, flush=True)
            tmp = STATUS.with_suffix('.tmp')
            tmp.write_text(json.dumps(sample))
            tmp.replace(STATUS)
            STOP.wait(30)
        except (OSError, ValueError, KeyError) as exc:
            if isinstance(exc, urllib.error.HTTPError) and exc.code == 401 and exc.url.startswith(JF + '/'):
                token = None
            denied = isinstance(exc, (ValueError, KeyError)) or getattr(exc, 'code', 0) in (401, 403)
            print('Media check unavailable:', type(exc).__name__, getattr(exc, 'code', ''), flush=True)
            STOP.wait(900 if denied else 60)
    if connected:
        try:
            request(QB + "auth/logout", {})
        except OSError:
            pass
    if token:
        try:
            request(JF + '/Sessions/Logout', {}, token)
        except OSError:
            pass  # Jellyfin can stop before the helper during host shutdown.


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, lambda *_: STOP.set())
    main()
