package com.acefina.mydeepal.community;
public final class ReadingsTest {
    public static void main(String[] args) {
        assert Readings.stopped("7E803410D00");
        assert !Readings.stopped("7E803410D00\r7E903410D10");
        assert !Readings.stopped("7E803410D");
        assert !Readings.stopped("");
        assert Readings.acknowledged("ATE0\r\r\nOK",true);
        assert !Readings.acknowledged("ATE0\rOK",false);
        assert !Readings.acknowledged("ERROR\rOK",true);
        assert !Readings.active(Readings.supply("12.7V"));
        assert !Readings.active(Readings.supply("NO DATA"));
        assert Readings.active(Readings.supply("13.0V"));
        assert Readings.supply("13.6V")==13.6;
        assert Readings.battery("7A9 05 62 F2 28 0F A0",1)==400.0;
        assert Readings.battery("7A90562F229177F",2)==0;
        assert Readings.battery("7A90562F2500D48",3)==3400;
        assert Readings.battery("7A90462F25239",5)==17;
        assert Readings.battery("7A90462F22F64",0)==100;
        for (String invalid:new String[]{"NO DATA","7A90462F22FFF","7A90462F22F66","7E80462F22F63",
                "7A90462F22F","7A90462F22F63\r7A90462F22F63","7A90462F25063"})
            assert Readings.battery(invalid,0)==null;
        assert Readings.codes("7E80443010133","43").equals("P0133");
        assert Readings.codes("7E8024300","43").equals("None reported");
        assert Readings.codes("NO DATA","43").equals("Unavailable");
        assert Readings.codes("7E8100843030123","43").equals("Unavailable");
        System.out.println("Android OBD parser checks passed");
    }
}
