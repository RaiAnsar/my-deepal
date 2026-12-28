package com.acefina.mydeepal.community;

import java.nio.charset.StandardCharsets;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.security.spec.ECGenParameterSpec;
import java.util.Base64;

public final class ControlProofTest {
    public static void main(String[] args) throws Exception {
        for (String bad : new String[]{"12345","1234567","12345x","１２３４５６","0000 0"}) {
            try { ControlProof.encrypt(bad); throw new AssertionError(); }
            catch (IllegalArgumentException expected) {}
        }
        String code=ControlProof.encrypt("012345");
        assert Base64.getDecoder().decode(code).length==256;
        assert !code.equals(ControlProof.encrypt("012345"));
        var generator=KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec("secp256r1"));
        var key=generator.generateKeyPair();
        String spki=Base64.getEncoder().encodeToString(key.getPublic().getEncoded());
        assert key.getPublic().getEncoded().length==91;
        String nonce="a".repeat(64);
        var signer=Signature.getInstance("SHA256withECDSA");
        for (String action:new String[]{"setup","lock","unlock","openWindows","closeWindows","openTrunk","closeTrunk"}) {
            String next="b".repeat(64);
            assert ControlProof.canRenew(action,false,nonce,"old",next,"new",true)==!action.equals("setup");
            assert !ControlProof.canRenew(action,true,nonce,"old",next,"new",true);
            assert !ControlProof.canRenew(action,false,nonce,"old",next,"new",false);
            assert !ControlProof.canRenew(action,false,nonce,"old",nonce,"new",true);
            assert !ControlProof.canRenew(action,false,nonce,"old",next,"old",true);
            assert !ControlProof.canRenew(action,false,nonce,"old","bad","new",true);
            String encrypted=action.equals("setup") ? code : "";
            byte[] data=ControlProof.input(nonce,action,spki,encrypted);
            assert new String(data,StandardCharsets.UTF_8).equals("mydeepal/control/v1\n"+nonce+"\n"+action+"\n"+spki+"\n"+encrypted);
            signer.initSign(key.getPrivate());
            signer.update(data);
            byte[] proof=signer.sign();
            signer.initVerify(key.getPublic());
            signer.update(data);
            assert signer.verify(proof);
            signer.update(ControlProof.input(nonce,"setup",spki,""));
            assert !signer.verify(proof);
        }
        try { ControlProof.input(nonce,"climate",spki,""); throw new AssertionError(); }
        catch (IllegalArgumentException expected) {}
        System.out.println("Control proof checks passed");
    }
}
