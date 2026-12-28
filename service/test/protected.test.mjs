import test from 'node:test';
import assert from 'node:assert/strict';
import { constants, publicEncrypt, createPublicKey } from 'node:crypto';
import DeepalClient from '../src/deepal/DeepalClient.js';
import { generateLoginKeypair } from '../src/deepal/crypto.js';
import { DeepalAPIError, DeepalRateLimitError, DeepalCommandSigningError } from '../src/deepal/errors.js';

test('hosted code exchange checks lockout and never populates the private PIN or authorization cache',async ()=>{
  const client=new DeepalClient();
  let remaining=0,verified=0;
  client._authed=async (path,body)=>{
    if (path===client.paths.securityCodeStatus) return {retryQuantity:remaining};
    assert.equal(path,client.paths.checkControlCode);
    assert.deepEqual(body,{safeCode:'ciphertext'});
    verified++;
    return {rcToken:'single-grant'};
  };
  await assert.rejects(client.exchangeControlCode('ciphertext'),DeepalRateLimitError);
  assert.equal(verified,0);
  remaining=2;
  assert.equal(await client.exchangeControlCode('ciphertext'),'single-grant');
  assert.equal(verified,1);
  assert.equal(client.controlPin,null);
  assert.equal(client.rcToken,null);
  assert.ok(!JSON.stringify(client.getSession()).includes('single-grant'));
});

test('hosted access commands use the supplied token, recheck permission at dispatch and never retry',async ()=>{
  const session=generateLoginKeypair(),client=new DeepalClient({session});
  const serial=publicEncrypt({key:createPublicKey(session.privateKeyPem),padding:constants.RSA_PKCS1_PADDING},
    Buffer.from('test-serial')).toString('base64');
  let sends=0,checks=0;
  client._authed=async path=>{ assert.equal(path,client.paths.serialNo); return serial; };
  const auth={rcToken:'for-this-grant',beforeSend:async()=>{ checks++; }};
  for(const [name,path,value,open] of [['setLocked','doors',true,false],['setLocked','doors',false,true],
    ['setWindows','windows',true,true],['setWindows','windows',false,false],
    ['setTrunk','trunk',true,true],['setTrunk','trunk',false,false]]) {
    client._request=async (route,body,options)=>{
      assert.equal(++sends,checks);
      assert.equal(route,client.paths[path]);
      assert.equal(options.auth,true);
      assert.equal(body.open,open);
      if (path==='windows') {
        assert.equal(body.command,'window');
        assert.equal(body.openType,10);
      }
      assert.equal(body.rcToken,auth.rcToken);
      assert.equal(body.vehicleId,'only-this-car');
      assert.ok(body.sign);
      return {commandId:'test'};
    };
    await client[name]('only-this-car',value,auth);
  }
  assert.equal(client.rcToken,null);
  await assert.rejects(client.setLocked('only-this-car',false,{...auth,beforeSend:()=>{throw Error('expired');}}),/expired/);
  assert.equal(sends,6);
  client._request=async()=>{ sends++; throw new DeepalAPIError('declined'); };
  await assert.rejects(client.setLocked('only-this-car',false,auth),/declined/);
  assert.equal(sends,7);
  client._authed=async()=> 'invalid serial';
  await assert.rejects(client.setLocked('only-this-car',false,auth),DeepalCommandSigningError);
  assert.equal(sends,7);
});
