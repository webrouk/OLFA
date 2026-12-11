"""
Phone numbering plans for the 244 countries in the sign-up list: country calling
code, the lengths a MOBILE number can have after it (national significant
number, no trunk 0) and, where it is fixed, how mobile numbers start. Written
by hand from the national numbering plans (ITU-T E.164 notifications); run
after editing to regenerate phone-plans.json (backend), phone_plans.dart (app)
and the preview copy. The app, the preview and the server read the same table.
"""
import json,re,subprocess
# iso: (lengths, mobile prefix regex or '', nanp area codes for +1xxx entries)
P = {
'AF':([9],'7'),'AL':([9],'6'),'DZ':([9],'[567]'),'AS':([7],''),'AD':([6],'[346]'),'AO':([9],'9'),'AI':([7],''),'AG':([7],''),
'AR':([10,11],''),'AM':([8],'[4-9]'),'AW':([7],'[5-9]'),'AU':([9],'4'),'AT':([10,11,12,13],'6'),'AZ':([9],''),'BS':([7],''),'BH':([8],'3'),
'BD':([10],'1'),'BB':([7],''),'BY':([9],'[234]'),'BE':([9],'4'),'BZ':([7],'6'),'BJ':([8,10],''),'BM':([7],''),'BT':([8],'[17]'),'BO':([8],'[67]'),
'BA':([8,9],'6'),'BW':([8],'7'),'BR':([10,11],''),'VG':([7],''),'BN':([7],'[78]'),'BG':([9],'[89]'),'BF':([8],'[5-7]'),'BI':([8],'[67]'),
'KH':([8,9],''),'CM':([9],'6'),'CA':([10],'[2-9]'),'CV':([7],'[59]'),'BQ':([7],''),'KY':([7],''),'CF':([8],'7'),'TD':([8],'[69]'),'CL':([9],'9'),
'CN':([11],'1'),'CX':([9],'4'),'CC':([9],'4'),'CO':([10],'3'),'KM':([7],'[34]'),'CG':([9],'0'),'CD':([9],'[89]'),'CK':([5],''),'CR':([8],'[5-8]'),
'HR':([8,9],'9'),'CU':([8],'5'),'CW':([8],'9'),'CY':([8],'9'),'CZ':([9],'[67]'),'CI':([10],'0'),'DK':([8],''),'DJ':([8],'77'),'DM':([7],''),
'DO':([7],''),'EC':([9],'9'),'EG':([10],'1[0125]'),'SV':([8],'[67]'),'GQ':([9],''),'ER':([7],'[17]'),'EE':([7,8],'5'),'SZ':([8],'7'),'ET':([9],'[79]'),
'FK':([5],''),'FO':([6],''),'FJ':([7],''),'FI':([6,7,8,9,10],'4|50'),'FR':([9],'[67]'),'GF':([9],'694'),'PF':([8],'8[79]'),'GA':([7,8],''),'GM':([7],''),
'GE':([9],'5'),'DE':([10,11],'1[5-7]'),'GH':([9],'[25]'),'GI':([8],'5'),'GR':([10],'69'),'GL':([6],''),'GD':([7],''),'GP':([9],'69'),'GU':([7],''),
'GT':([8],'[3-5]'),'GG':([10],'7'),'GN':([9],'6'),'GW':([9],'9'),'GY':([7],'6'),'HT':([8],'[34]'),'HN':([8],'[389]'),'HK':([8],'[4-9]'),
'HU':([9],'(20|30|31|50|70)'),'IS':([7],'[6-8]'),'IN':([10],'[6-9]'),'ID':([9,10,11,12],'8'),'IR':([10],'9'),'IQ':([10],'7'),'IE':([9],'8'),
'IM':([10],'7'),'IL':([9],'5'),'IT':([9,10],'3'),'JM':([7],''),'JP':([10],'[789]0'),'JE':([10],'7'),'JO':([9],'7[789]'),'KZ':([10],'7'),
'KE':([9],'[17]'),'KI':([8],''),'XK':([8],'4'),'KW':([8],'[569]'),'KG':([9],''),'LA':([10],'20'),'LV':([8],'2'),'LB':([7,8],'[378]'),'LS':([8],'[56]'),
'LR':([7,8,9],''),'LY':([9],'9'),'LI':([9],'7'),'LT':([8],'6'),'LU':([9],'6'),'MO':([8],'6'),'MG':([9],'3'),'MW':([9],'[89]'),'MY':([9,10],'1'),
'MV':([7],'[79]'),'ML':([8],'[5-9]'),'MT':([8],'[79]'),'MH':([7],''),'MQ':([9],'69'),'MR':([8],'[2-4]'),'MU':([8],'5'),'YT':([9],'639'),
'MX':([10],''),'FM':([7],''),'MD':([8],'[67]'),'MC':([8,9],'[46]'),'MN':([8],'[89]'),'ME':([8],'6'),'MS':([7],''),'MA':([9],'[67]'),'MZ':([9],'8'),
'MM':([8,9,10],'9'),'NA':([9],'8'),'NR':([7],''),'NP':([10],'9'),'NL':([9],'6'),'NC':([6],''),'NZ':([8,9,10],'2'),'NI':([8],'[578]'),'NE':([8],'[7-9]'),
'NG':([10],'[789]'),'NU':([4,5,6,7],''),'NF':([6],''),'KP':([8,9,10],''),'MK':([8],'7'),'MP':([7],''),'NO':([8],'[49]'),'OM':([8],'[79]'),
'PK':([10],'3'),'PW':([7],''),'PS':([9],'5[69]'),'PA':([8],'6'),'PG':([8],'7'),'PY':([9],'9'),'PE':([9],'9'),'PH':([10],'9'),'PN':([9],''),
'PL':([9],'[4-8]'),'PT':([9],'9'),'PR':([7],''),'QA':([8],'[3-7]'),'RO':([9],'7'),'RU':([10],'9'),'RW':([9],'7'),'RE':([9],'69'),'WS':([5,6,7],''),
'SM':([8,9,10],'6'),'SA':([9],'5'),'SN':([9],'7'),'RS':([8,9,10],'6'),'SC':([7],'2'),'SL':([8],''),'SG':([8],'[89]'),'SX':([7],''),'SK':([9],'9'),
'SI':([8],'[3-7]'),'SB':([7],''),'SO':([8,9],'[679]'),'ZA':([9],'[6-8]'),'GS':([5],''),'KR':([9,10],'1'),'SS':([9],'9'),'ES':([9],'[67]'),'LK':([9],'7'),
'BL':([9],'69'),'SH':([4,5],''),'KN':([7],''),'LC':([7],''),'MF':([9],'69'),'PM':([6],''),'VC':([7],''),'SD':([9],'9'),'SR':([7],'[6-8]'),
'SJ':([8],'[49]'),'SE':([9],'7'),'CH':([9],'7'),'SY':([9],'9'),'ST':([7],'9'),'TW':([9],'9'),'TJ':([9],''),'TZ':([9],'[67]'),'TH':([9],'[689]'),
'TL':([8],'7'),'TG':([8],'9'),'TK':([4,5,6,7],''),'TO':([7],''),'TT':([7],''),'TN':([8],'[2-579]'),'TM':([8],'6'),'TC':([7],''),'TV':([5,6,7],''),
'TR':([10],'5'),'VI':([7],''),'UG':([9],'7'),'UA':([9],'[3-9]'),'AE':([9],'5'),'GB':([10],'7'),'US':([10],'[2-9]'),'UY':([8],'9'),'UZ':([9],''),
'VU':([7],'[57]'),'VA':([10],'3'),'VE':([10],'4'),'VN':([9],'[35789]'),'WF':([6],''),'EH':([9],'[67]'),'YE':([9],'7'),'ZM':([9],'[79]'),'ZW':([9],'7'),
'AX':([6,7,8,9,10],'4|50'),
}
# Dominican Republic / Puerto Rico: other area codes typed as a full 10-digit number
NANP_EXTRA={'DO':['809','829','849'],'PR':['787','939']}
src=open(__import__('os').path.join(__import__('os').path.dirname(__file__),'../../../mobile/lib/shared/reference/reference_data.dart')).read()
dial=dict(re.findall(r"Country\('([A-Z]{2})', '\+(\d+)'",src))
assert set(dial)==set(P), (set(dial)^set(P))
def example(iso,L,pre):
  n=max(L) if iso not in('AT','FI','AX','ID','MM','NZ','RS','SM','KP','LR','NU','TK','TV','WS','MY','KR','MC') else sorted(L)[len(L)//2]
  alt=(pre or '').strip('()').split('|')[0]
  first=re.sub(r'\[(.)[^\]]*\]',r'\1',alt) or ('2' if dial[iso].startswith('1') else '1')
  digits=(first+'0123456789012345')[:n]
  if iso in('US','CA'): digits='2015550123'
  elif not pre and dial[iso].startswith('1') and n==7: digits='2345678'
  return digits
# real-looking examples where the generic one would read oddly
EXAMPLES={'GB':'7400123456','EG':'1012345678','DE':'15123456789','FR':'612345678','IN':'9812345678','PK':'3012345678','TR':'5321234567','RU':'9123456789','IT':'3123456789','JO':'791234567','MA':'612345678','DZ':'551234567','KW':'50012345','QA':'33123456','BH':'36001234','OM':'92123456','LB':'71123456','IQ':'7901234567','NG':'8021234567'}
out={}
for iso in sorted(P):
  L,pre=P[iso]
  e={'d':dial[iso],'l':L}
  if pre: e['p']=pre
  if iso in NANP_EXTRA: e['a']=NANP_EXTRA[iso]
  e['x']=EXAMPLES.get(iso) or example(iso,L,pre)
  out[iso]=e
# sanity: examples validate
for iso,e in out.items():
  x=e['x'];assert len(x) in e['l'],iso
  if 'p' in e: assert re.match('^(?:'+e['p']+')',x),(iso,x)
  assert x[0]!='0' or e.get('p','').startswith('0'),(iso,x) # a leading 0 is read as the trunk prefix
json.dump(out,open(__import__('os').path.join(__import__('os').path.dirname(__file__),'phone-plans.json'),'w'),ensure_ascii=False,separators=(',',':'))
print(len(out))

# ── the app's copy (Dart) ──
import os
here=os.path.dirname(os.path.abspath(__file__))
dart=os.path.join(here,'../../../mobile/lib/shared/reference/phone_plans.dart')
rows=[]
for iso,e in out.items():
  parts=[f"'{e['d']}'", '['+', '.join(map(str,e['l']))+']', (f"r'{e['p']}'" if 'p' in e else 'null'), f"'{e['x']}'"]
  if 'a' in e: parts.append('areas: ['+', '.join(f"'{a}'" for a in e['a'])+']')
  rows.append(f"  '{iso}': PhonePlan({', '.join(parts)}),")
open(dart,'w').write('''// GENERATED by backend/src/reference/gen-phone-plans.py — do not edit by hand.
// The same table the server checks numbers with (phone-plans.json).
import 'phone_plan.dart';

const phonePlans = <String, PhonePlan>{
'''+'\n'.join(rows)+'\n};\n')
print('dart', len(rows))
