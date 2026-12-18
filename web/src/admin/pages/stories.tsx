import React from 'react';
import { GET, POST } from '../api';
import { Badge, Btn, Page, useAction, useFmt, useLoad, useT, View } from '../ui';

type StoryItem = {
  id: string;
  kind: 'image' | 'video';
  url: string | null;
  posterUrl: string | null;
  durationMs: number | null;
  postedAt: string;
  user: { id: string; profile: { displayName: string; countryCode: string } | null };
  moderation: { flagged?: boolean; provider?: string } | null;
};

/** v0.68: stories held back — flagged by the automated scan, or waiting because no classifier is set up. */
export function StoriesQueue() {
  const { t } = useT();
  const f = useFmt();
  const act = useAction();
  const load = useLoad(() => GET<StoryItem[]>('admin/stories'));
  const decide = async (id: string, ok: boolean) => {
    if (await act.run(() => POST(`admin/stories/${id}/${ok ? 'approve' : 'reject'}`, {}), t(ok ? 'st.approved' : 'st.rejected'))) load.reload();
  };
  return (
    <Page title={t('nav.stories')} actions={<Btn kind="ghost" onClick={load.reload}>{t('refresh')}</Btn>}>
      <p className="muted">{t('st.intro')}</p>
      <View load={load} empty={(d) => d.length === 0}>
        {(list) => (
          <div className="grid-3">
            {list.map((s) => (
              <div className="panel" key={s.id}>
                {s.kind === 'video' && s.url ? (
                  <video src={s.url} poster={s.posterUrl ?? undefined} controls muted style={{ width: '100%', borderRadius: 10, aspectRatio: '9 / 16', background: '#000' }} />
                ) : (
                  <img src={s.url ?? s.posterUrl ?? ''} alt="" style={{ width: '100%', borderRadius: 10, aspectRatio: '9 / 16', objectFit: 'cover', background: '#eee' }} />
                )}
                <p style={{ margin: '10px 0 4px' }}>
                  <a href={'#/users/' + s.user.id}>{s.user.profile?.displayName ?? '—'}</a> · {s.user.profile?.countryCode ?? ''}
                </p>
                <p className="muted" style={{ margin: '0 0 10px' }}>
                  {f.date(s.postedAt)} {s.moderation?.flagged ? <Badge tone="wine">{t('st.flagged')}</Badge> : <Badge>{t('st.unscanned')}</Badge>}
                </p>
                <div style={{ display: 'flex', gap: 8 }}>
                  <Btn disabled={act.busy} onClick={() => decide(s.id, true)}>{t('st.approve')}</Btn>
                  <Btn kind="danger" disabled={act.busy} onClick={() => decide(s.id, false)}>{t('st.reject')}</Btn>
                </div>
              </div>
            ))}
          </div>
        )}
      </View>
    </Page>
  );
}
