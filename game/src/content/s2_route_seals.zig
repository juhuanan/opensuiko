//! Original US retail route origin seals; only digests, no original scripts/assets.
//! Ordered by native region/area. Empty and unregistered owners are retained.
const std = @import("std");
const Entry = struct { area: u8, digest: []const u8 };
pub const field_counts = [_]u8{ 26, 21, 31, 20, 17, 7, 18, 17, 15, 24, 37 };
const world_count = 11;

pub fn matches(region: u8, area: u8, hash: [32]u8) bool {
    var offset: usize = 0;
    const count: usize = if (region < field_counts.len) blk: {
        for (field_counts[0..region]) |n| offset += n;
        break :blk field_counts[region];
    } else if (region == 12) blk: {
        for (field_counts) |n| offset += n;
        break :blk world_count;
    } else return false;
    const encoded = std.fmt.bytesToHex(hash, .lower);
    for (entries[offset..][0..count]) |row| {
        if (row.area == area) return std.mem.eql(u8, &encoded, row.digest);
    }
    return false;
}

const entries = [_]Entry{
    // Native region 0.
    .{ .area = 0, .digest = "3a422a59f5017f5ffcd61580aeb1299fc62be369b246825a2ad409b85815bcb6" }, // VA01
    .{ .area = 1, .digest = "febf3dc39b851797f09057e2c83b907107281ea3e4e0295d47063036f0fd37df" }, // VA02
    .{ .area = 2, .digest = "f78fb700762b42aa4f17011cce696ad22b0ea168dc970746e9aaf90b72363b49" }, // VA03
    .{ .area = 3, .digest = "ec21a110c265863fa548b7eef7737af7b1868bd389d530481ed3195348aae223" }, // VA04
    .{ .area = 4, .digest = "7889c5da3fadfbe6f23ddb5ce2fce9b19f44771f22e609bd1acab2f41c94c7a7" }, // VA05
    .{ .area = 5, .digest = "53027bd8da8eba3979c5f18c95b771ec5c98effe3077d685e579348c6e8e5979" }, // VA06
    .{ .area = 6, .digest = "3b8e166d03ec31e05a241dd6d3abb8922c1969ad96a5041e73cff3f01b702d6d" }, // VA07
    .{ .area = 7, .digest = "2f7f23a95500704fd3e731b79ea3d21d665afdf55b8949a9bdc5b0c88f2e2027" }, // VA08
    .{ .area = 8, .digest = "26844510b088d344cbea04b1b4803dc76d05a7a88b9505d7ced89e674942bbaa" }, // VA09
    .{ .area = 9, .digest = "e443544cc3093e123e14991c412185960cc076477057ef931c569c824dc3d65e" }, // VA10
    .{ .area = 10, .digest = "58f1edd26ed72f7416ec588347e7b96b93fc3acfc810419662cdc02b338368ac" }, // VA11
    .{ .area = 11, .digest = "ed6f725321c9a626f6df3ce4eeb736397b5836806777c78f7f3f201aa06f4bd7" }, // VA12
    .{ .area = 12, .digest = "229b82e0f81b498fcb8f9443ed1c892f0a142d51e9ed04db56b46945e2fcbc08" }, // VA13
    .{ .area = 13, .digest = "68084f28d5a4e89a7fec6dd038161f69ad4dc3860b5e3863ab8018288bfc8599" }, // VA14
    .{ .area = 14, .digest = "12e802e1f79f48c0006475dd31402b499ea9e13f7465fb5adc0792710fe9bdcb" }, // VA15
    .{ .area = 15, .digest = "2545a26dae2c0f80e2b1b44ce55953b86e8168349a66a458e92ea616a53bfc89" }, // VA16
    .{ .area = 16, .digest = "614f71425b9d7ef65393b55ef12b331ab69125598ea4a7356e534c33f161e2be" }, // VA17
    .{ .area = 17, .digest = "2bd5b0a8fe80e3cda0075f16563f02d89d0cc2c9f6a12559e86eebebe720c843" }, // VA18
    .{ .area = 18, .digest = "7b9a52c5fae5f2678f273aa7ed51f30135416ab572defe0ac3512cf150fb17d2" }, // VA19
    .{ .area = 19, .digest = "a8e0001203837f0ca61d38b6119f98b2ae487e1979c55832f8d94349674ac4c5" }, // VA20
    .{ .area = 20, .digest = "ce383c3d5a37cf3ff016a8dcd32175c6ddc64f36d1ccbeaf6aec2b07b993a7c5" }, // VA21
    .{ .area = 21, .digest = "65c6c055b3da4e597892bb8a3e4a98d54e5185e7a9267e0bbc84c486f5ffc970" }, // VA22
    .{ .area = 22, .digest = "feebd25c70a33a605ae8a9abcdd75ee3ce884e4c1b16a8e7e4e0aa65ea4a4d91" }, // VA23
    .{ .area = 23, .digest = "ad2f5d12a2ed216754d82be19a78a39ba8e96ed8e87c23e0ae31ab45acf046b1" }, // VA24
    .{ .area = 24, .digest = "970edd4123a6c7f73141fa88f0131fde47608c186e666b10f793b7607a3d6a76" }, // VA25
    .{ .area = 25, .digest = "d6ce945ae450c00fa72289944330d3c18253d04d4179026168a633013ae62819" }, // VA26
    // Native region 1.
    .{ .area = 0, .digest = "9fadba3c68ee1113db7ee188514293865ad8609fb7abd0de2e708cef292e5c72" }, // VB01
    .{ .area = 1, .digest = "903c42ae73dfc448edbb162e3c1699a3dcee0593d78b3bd3d89af617647734b4" }, // VB02
    .{ .area = 2, .digest = "38b9f756f221fb3a55293707c1bb62f6fc99d98379a53f14648b5919351d0f2f" }, // VB03
    .{ .area = 3, .digest = "5b8219f4a56b618fae0aad60b6c00342c5f3b1148f8c26270838199ef7666f1f" }, // VB04
    .{ .area = 4, .digest = "260908fc43167a51337c79879306e0332f2c781d42fa4639aa70ce7aa1cd1e4b" }, // VB05
    .{ .area = 5, .digest = "4b8679d3ad8406466fc7af16ed137db881142b28dc75e6419cadce5bff6f9b81" }, // VB06
    .{ .area = 6, .digest = "59ccd321bfa3d0aefe115e4d349aba226d118ab8c078f24122ad87b34023de1d" }, // VB07
    .{ .area = 7, .digest = "53f4962d2aa5fe493b3c117cf28583c4ba91b824bf63a12b43c2bea16d330166" }, // VB08
    .{ .area = 8, .digest = "4029444caff768dd3a05d740f6f497f9be78dfaa549f43858baa39947cf68b88" }, // VB09
    .{ .area = 9, .digest = "9f500081a069c0f60284eb36206f8cc8ba6c21f559b24a7ce5bbcd90de911cef" }, // VB10
    .{ .area = 10, .digest = "257dc8b408cee8b1b5319b32108eb1cddef05a55fcfcb97e0a6494db076eecb0" }, // VB11
    .{ .area = 11, .digest = "8701d22cb93e2b8c26e9e4de399f3c77291a80b958cb5c2b1fe4e0b714faf8c2" }, // VB12
    .{ .area = 12, .digest = "61a0907f04cbec70628100519bc4c887e26139634f0eb91dc01cd81b86f51e7c" }, // VB13
    .{ .area = 13, .digest = "6d6fdd96e9e363a85328d863c9ab6f856de197a88659841585c90b77db1b32a1" }, // VB14
    .{ .area = 14, .digest = "20569e497e653d483540bf55834f6bf90f3774475b9afd95eb0d90750ffbd7b2" }, // VB15
    .{ .area = 15, .digest = "d0cd879cd4e887bda49c6f69973d23dc46a651a1cfd24f5e5d64feabb4b26e82" }, // VB16
    .{ .area = 16, .digest = "a92b12a12b90c312abd7c537ae3837aa2de34bde8eda6bf93fed5ae17a8d0b34" }, // VB17
    .{ .area = 17, .digest = "a8744ff9ced19eeccc74f27d0d812b938f94f3a0b9c60fca4232f63acbfc5a06" }, // VB18
    .{ .area = 18, .digest = "0c1708d6c11d679538178f6db00ae80918156afaa4b40e6f4c9e951475e7c078" }, // VB19
    .{ .area = 19, .digest = "73b045a05d1ae659b81e7f86919f2830365bd5ce9a3bafeaa39f9762db8437db" }, // VB20
    .{ .area = 20, .digest = "e8dcc3b3e9c458e8cf6c6e7788facfdaa03d4be463fbcc4c271de8dab36ec629" }, // VB21
    // Native region 2.
    .{ .area = 0, .digest = "84af329f680df68c1315ce4d10d3aa965466340dfef6f22f39a670e2ad6b6427" }, // VC01
    .{ .area = 1, .digest = "260a62d4866824e8d46c2f1e7dfeb151ea309af10c3647d101c6844c5f882e96" }, // VC02
    .{ .area = 2, .digest = "0559455aad32591b35e49d37133f53dd999f630d4a0f9586119d525ffb46f549" }, // VC03
    .{ .area = 3, .digest = "c6d370a366346b0993a24d99f8e917a3e77f954b251603888df77e41a2979a6e" }, // VC04
    .{ .area = 4, .digest = "143fb8479b7ef12b6dd5241b8fa188d20f5f968b3a924b9dbd97c597a973f2c9" }, // VC05
    .{ .area = 5, .digest = "b79fd5a395c4809dce52f4bf5ba860a8b26d15167a2d7e1c18fce4f7b6d376c2" }, // VC06
    .{ .area = 6, .digest = "3e01cff7e99e0ce28f358f7df9763f35518fa7be5ed103eddaccc7b63de5e301" }, // VC07
    .{ .area = 7, .digest = "277aa4fdb912f28a11496ba3fa7b84c6cdb6f2ec7dbf34f5a0193f4691e616d7" }, // VC08
    .{ .area = 8, .digest = "57d3d65c541b83b15ce59f5cb0a3cb11f7eb9fc408767d57d332561c74afa975" }, // VC09
    .{ .area = 9, .digest = "9d03732bdfb91f3ee01af2f1157542f5e984f2e9f332b1afd2d5cef3ce40c398" }, // VC10
    .{ .area = 10, .digest = "08cb8410c52e02beadbd8b4d7fe337c960a0cfab3ec113d3039295b55a241435" }, // VC11
    .{ .area = 11, .digest = "a6f0f2b4496dc7adf05e15c906ee3cb6c25ca93fd11d16137055303d78c691bf" }, // VC12
    .{ .area = 12, .digest = "db42ff6f704bfcb228ab25e3f299aad792b272cee7790977d9b286ce07c990e0" }, // VC13
    .{ .area = 13, .digest = "68a1e3178c532838563809dd71026d8696cfda076b4a8a38d9d8dc00f03c13f1" }, // VC14
    .{ .area = 14, .digest = "07cdb023bc950e4cf632c5ba53cd596daf2bd9ab0bc20354fe342f178fa1263c" }, // VC15
    .{ .area = 15, .digest = "e22082084b1ae2dcd8bec30d02286bea6429e2e1fd2d97ed4d9cd0ed5b5c5d06" }, // VC16
    .{ .area = 16, .digest = "e8ae1f0687be462c79ef8d730544d6ca9518cb0a38f7f494a4818742444ef812" }, // VC17
    .{ .area = 17, .digest = "164c91dca301cd529fa7644c33b8ed400045a0853c5ebab2c7b8fdd5879633c8" }, // VC18
    .{ .area = 18, .digest = "b12044e115c9df87468d61046a2ddea56ba248bd290110d476c42277f8a9affd" }, // VC19
    .{ .area = 19, .digest = "7bed15b68b65511d547717cddcadc97e1d409d7ba1e5f13c0bb0000acec82023" }, // VC20
    .{ .area = 20, .digest = "b037e56ea6d430697627dabca58a931f39d5286bff1cdaea24e56b9007e76174" }, // VC21
    .{ .area = 21, .digest = "f236576e9fedce9f786da61f10446641bd0099aca262ebe7e0c3961445c1b8f4" }, // VC22
    .{ .area = 22, .digest = "832a0c7c63b17b8d200a9837343a4dd5e0c538c944d7163380c8e3a5b475947d" }, // VC23
    .{ .area = 23, .digest = "032812ddcaec0f9d5041adcf4d00c910a4f218e1ee4c29a6b0b021aaa6d05eab" }, // VC24
    .{ .area = 24, .digest = "df0e422b67933bf3ba8605caddd9a88f2deea9c466f978d5f17891891ddab33f" }, // VC25
    .{ .area = 25, .digest = "cbaf6f9bd85961844856bb200339bfb3a4885df0a201253719b324352711b013" }, // VC26
    .{ .area = 26, .digest = "db5a98a24e0a5c5a3d0d0c547746466e8d4095c0760494a2f814dfa431e3d567" }, // VC27
    .{ .area = 27, .digest = "763ee2d0e3e003497da04131dd3b833dd0c788ec8c359a2fe3941d7b02addfad" }, // VC28
    .{ .area = 28, .digest = "c17e0847c8b344b46e088e7fe122cfea51ddce2f97b18a515ec4e56bfeb4a27c" }, // VC29
    .{ .area = 29, .digest = "adbf033b9b13c24263f728f473d5825d5f6683d771e932d60f65dd67dd00ff1d" }, // VC30
    .{ .area = 30, .digest = "204c9452a2d5198d17ad251107258687d40f8918b933a795fdbab9a9f07bceca" }, // VC31
    // Native region 3.
    .{ .area = 0, .digest = "a4556e5f6683254ad4e4c04e3a3b47c4cf18c5b71091b3898304d30ac20a662b" }, // VD01
    .{ .area = 1, .digest = "9739ad22a85ed4ddbc41b8b341e32488d44638c2f3ca921c2aba40a1f957a572" }, // VD02
    .{ .area = 2, .digest = "afe80b33fe5b764e78e118b33676d2a5d9d7ad2b87905d047734481fe2183ea9" }, // VD03
    .{ .area = 3, .digest = "c2e21406081a805504dfd092f1b8c5911dc5923069afa5283e5932aa86bacedb" }, // VD04
    .{ .area = 4, .digest = "d163709068d0f64cec4d7bb8d9b0a9ab33494c1c36d6ed1ada38dd996d19d2c5" }, // VD05
    .{ .area = 5, .digest = "0b0acb3cfdb7b4750648196f49c7b3bbfa8bf1153f02b59c837148e60e855b77" }, // VD06
    .{ .area = 6, .digest = "202788349f6a0d69c41d15499e1dc16908363e33eb6b65ce9fe8d690e7ac8e12" }, // VD07
    .{ .area = 7, .digest = "20cf7329f35260aceb7ce1012994f8a1e4f9029547b5a270322d9d7e5bedc023" }, // VD08
    .{ .area = 8, .digest = "56f21d0a30d30c7f183b8d69d4a72db324d5d923ae0bc23598f1fe4cbe17fdb4" }, // VD09
    .{ .area = 9, .digest = "d414ff98678e757a788534131279176d8d73f78645000f5fa6a970d4b12a361c" }, // VD10
    .{ .area = 10, .digest = "227539fcd75aeb1507ea130d36ff48f1ccb5184faf6239dfc43d386b063e06ea" }, // VD11
    .{ .area = 11, .digest = "07065b4f21f1f48d7e88580ba7ac67952eb62e9a3d072d6dd4009e8524a95ef1" }, // VD12
    .{ .area = 12, .digest = "860097f243956c0baa6fdfe8bed347d73ec065484d365de61c7aba131815f21b" }, // VD13
    .{ .area = 13, .digest = "ec29275e5aabea65503aba627a52d06eea269d0056017e259d80d9d007561bb8" }, // VD14
    .{ .area = 14, .digest = "0d57e039535b071b7dfce0e9670add0d2929b7f73c0e3a9d7894123e045191f5" }, // VD15
    .{ .area = 15, .digest = "ded39431fbefdef22578ff8d670155a0ee2419ecc5b2f6c8665301493142c65a" }, // VD16
    .{ .area = 16, .digest = "d0055e973e55f4bfa54b81b90790d52d5c3f2c953678b89f5f0ad68e74e4c5c7" }, // VD17
    .{ .area = 17, .digest = "f7371f1c147ce00d97a336f5cf529bdde9f541e5217012908d21e89a4748c0bf" }, // VD18
    .{ .area = 18, .digest = "0fd173e57d1bf730f6f40e49fb8ca061973bb63b0d36aea3b34e2113b5bec6cf" }, // VD19
    .{ .area = 19, .digest = "d57e909d42a43957fd620c996f49be68aa00f6648c262057a88dfb1761d6357d" }, // VD20
    // Native region 4.
    .{ .area = 0, .digest = "caa9cce3767b4cbefb6a165e4dee9f018b3076fd52870dc614e4c729c488332c" }, // VE01
    .{ .area = 1, .digest = "3eca92f13af5dd8fd2f210062fb1e0bbbfc370730e12c13e53d5e28afb880f9c" }, // VE02
    .{ .area = 2, .digest = "5517a33218005042be2435e52bdcae2640c4416f2240cc297c54e061dbde95d8" }, // VE03
    .{ .area = 3, .digest = "fe539a706787ae95d23052e3c7913cb74a5358f1a1ae3dcd89dae871690e74d6" }, // VE04
    .{ .area = 4, .digest = "4cb11254ebb6cb3c3059c3b439610f10261b7ff7fb42719d9a26d0703a22385c" }, // VE05
    .{ .area = 5, .digest = "820ad272f5cc1d36ed71a82adfba70f09926dbd0abdf4be73fc731860abc24a0" }, // VE06
    .{ .area = 6, .digest = "6cd7c0e561e87798d525d5315205bcbb3e5a8c56d5831c24772817237ce64c2e" }, // VE07
    .{ .area = 7, .digest = "a4370b1fa6de856561c5a4c8f2065964a5a4f456a0f9ceb786d2886cdfd5281b" }, // VE08
    .{ .area = 8, .digest = "6bb346a6a0317fb9ebfcfb99f730cf2a94a68d0fa927d3a2b7c7beb9372a648e" }, // VE09
    .{ .area = 9, .digest = "b1e6d94e737367376852e3eb6069a02763d6f75cd21f46f2c9383fcb2b806d76" }, // VE10
    .{ .area = 10, .digest = "78f921f3ed6670dc600718b0851436a4dae5a51c0fedf1c095561fb11f78a757" }, // VE11
    .{ .area = 11, .digest = "870346a9d5cc42059c64fa4a841db7af9df0548f34c3c87d88013ec6233530c2" }, // VE12
    .{ .area = 12, .digest = "3c931269a8896d3a53175f879ae1fe3400379ada16c563df77ccfab1c24b383b" }, // VE13
    .{ .area = 13, .digest = "4f94ac3f14505bd9f900bb7eb1b34be6944e1b7bd8a6e01eb64a12d1023cc311" }, // VE14
    .{ .area = 14, .digest = "894932a1138d1c0b6545ca6508042f19705f311771d1b87fabfed134da22f99f" }, // VE15
    .{ .area = 15, .digest = "e0ecc1f55412bd5cb80266f042a56b2c11e19e86604375be5b38e6254e8a0b8c" }, // VE16
    .{ .area = 16, .digest = "4d3c5e8a73ca241323878cf95233c1a7b92d8351b40d122937e1e41760933847" }, // VE17
    // Native region 5.
    .{ .area = 0, .digest = "ed1c8e381d5affcc43e859767bca93785c3ac375fbacd303beb228b8adeb393b" }, // VF01
    .{ .area = 1, .digest = "41a696d9b1e0a2f64e42850317df551fec5c548b8614fdeca2c43bf2b72ddbea" }, // VF02
    .{ .area = 2, .digest = "0cc2b86a2ce0969256e4dd4f5b204ef77f16caab9d7c39c97d863209640d1911" }, // VF03
    .{ .area = 3, .digest = "82562f33e93d6ed79f6e912b3bac75c311061dcb19e6710961d20fa8f1cedac1" }, // VF04
    .{ .area = 4, .digest = "b559832294fa0525888747b1c4d132ec215fe0d717acae7711ff55985d622adf" }, // VF05
    .{ .area = 5, .digest = "181168b600692210afe184ab3d9bd30d075806e85631b589e0013c8a09d65815" }, // VF06
    .{ .area = 6, .digest = "c2936284f3d627ed11665fa3080fabe99c8b0cb4c2c350f4fc149d0768764717" }, // VF07
    // Native region 6.
    .{ .area = 0, .digest = "1a790928b52e2f206884267c3262b4902f3fcd961e1647d1924c538dd9b56dd9" }, // VG01
    .{ .area = 1, .digest = "ad81fd4200272ed619d11ac93ba86d3d705ec2d6b9fae62ba075378bf2ae0d7a" }, // VG02
    .{ .area = 2, .digest = "6b14b8cfd4b12b3000847013261782fea1840250428a8ad28008dfb07bff30ed" }, // VG03
    .{ .area = 3, .digest = "69d2c5aa2c8517a1ae32a28abc9d21eccbfd6ac0a617b85a00f8856db8f29a39" }, // VG04
    .{ .area = 4, .digest = "651bd3e21973aafcdd3310a4c48d03f1feafcae58111ae6083eb5691f9777f6a" }, // VG05
    .{ .area = 5, .digest = "9d5fbd19e78716c65b965b7108d1e60f5925686ddfa5defdf8a0fc94920d67dc" }, // VG06
    .{ .area = 6, .digest = "550f5db73ce68dd3eef45234334f0e5efd8897d85b4ef529109e6808615c0100" }, // VG07
    .{ .area = 7, .digest = "351aad195eae68ea965d8a96131e246da61f828b3dc9c29329c6b6bbe1598bb5" }, // VG08
    .{ .area = 8, .digest = "daa4c02d276e9c79427f7ad2085eb5e23554cd69d900a55a5e731643bd7cf109" }, // VG09
    .{ .area = 9, .digest = "254401eb6a76ff17d252ca4c42711c50618362e9cf7e804442ccc4dbedf40e0f" }, // VG10
    .{ .area = 10, .digest = "89f647ca759b3831a79626700f66585861c260b9097e29ae591eaffe3a47a885" }, // VG11
    .{ .area = 11, .digest = "a5af2d65c913ae79d5dbb583edce07bb7be2f4e7e3c272b79f5e364cab13d900" }, // VG12
    .{ .area = 12, .digest = "70b2f07bca7bd88673a79fe500b2c9765595113d01b73db96abfbda8e453fe1d" }, // VG13
    .{ .area = 13, .digest = "7d93a9a0e17536c6d666e4762fcac1abbecdc77279b313bafc031f6ca936f20e" }, // VG14
    .{ .area = 14, .digest = "6611083625af2ffdf7f3c04c992756869da2cb588799699ea829808daf573e97" }, // VG15
    .{ .area = 15, .digest = "3fd182748acb9eae83f57947971df2409af9570364e416600d23bb4794ad29ca" }, // VG16
    .{ .area = 16, .digest = "eec8f95e4970a5aee3836e11b867363dbe833cefe3224d71db00c2513a45a057" }, // VG17
    .{ .area = 17, .digest = "768fa28e3eab5e4a8f24e146712ceffdad57893f59190ec9b1e4e8016c61f8ce" }, // VG18
    // Native region 7.
    .{ .area = 0, .digest = "1f1215d1a982fe5619f5632ada2bcd656434e1c0439b63d69bc5f36fe3e69184" }, // VH01
    .{ .area = 1, .digest = "f6010fc1b7ec140ac40a69f61c91ab2e9788f4ab161abdf8c5c7c490f6689214" }, // VH02
    .{ .area = 2, .digest = "22a5255ef17ce88e9920f1cddd09440b428413269adaafd2058dac2aca9d55c3" }, // VH03
    .{ .area = 3, .digest = "568346c6744682c537886bbf94b3350e0eb8540ebf65d332c1532df830f7b073" }, // VH04
    .{ .area = 4, .digest = "21058a91b69c653384225dece9f6d46e76359cbddc98870acf5cb6ad84d8a8d1" }, // VH05
    .{ .area = 5, .digest = "11ad37b6dcd8a1a309f3802bc8c52832610f2d48907e3d168f1a27f64c0d1fde" }, // VH06
    .{ .area = 6, .digest = "4d51cf1df3e7d0e16f3443c6e0d3cf12cea2ff1af8623b509ea0ceeec17a0a8b" }, // VH07
    .{ .area = 7, .digest = "e98c432250cb2694efa94678f7bb13097fa4c3973e76b60931b6aecb30ff4c33" }, // VH08
    .{ .area = 8, .digest = "809ac460ac1e8b1e7cec8ea5014397cb0c606a94f81508c04d31a97693059183" }, // VH09
    .{ .area = 9, .digest = "279a6b09a7f05ca9225ce633d68714d88975cb4a327d0712118c57c371ba4906" }, // VH10
    .{ .area = 10, .digest = "c9b18dbdc7132eba9c69850d34b09f0197a8083afcaeb11de2d31efd18d18672" }, // VH11
    .{ .area = 11, .digest = "534a2d7071bf18bf723c99847cf6369f40b847a4c38bb6b03212c15b85f3a412" }, // VH12
    .{ .area = 12, .digest = "1d0e0033b5bd8ee0907d7ba32f3a37e3a4f67a4b780541dcaace597adf2332c2" }, // VH13
    .{ .area = 13, .digest = "233ee01669293baa60bf58231bda7d470b974e11a8c4941eb7852af97a64e3d2" }, // VH14
    .{ .area = 14, .digest = "f195752d89e96f5ff4b89fd6daffd8e9cbcc7e9a0f425851a9806c852583fce0" }, // VH15
    .{ .area = 15, .digest = "5473d4a0ae1a2d8c4ac1c7410d34e848b6371896a1c1e8d35193d8440a7961b8" }, // VH16
    .{ .area = 16, .digest = "af90d8805aacfe058b523a6289d2ced7efc69d70516f5e5c8ff55b5bbc91a7ab" }, // VH17
    // Native region 8.
    .{ .area = 0, .digest = "dff859c14b18f0efb83ae958b2bc5ea79100319ed9df40139ab45057cedd11e4" }, // VI01
    .{ .area = 1, .digest = "596e09bfb2df55913c280e9a71227c5d4b4c2b271328b7429538e84f37735d54" }, // VI02
    .{ .area = 2, .digest = "b108a980cfd4c825ec5c31cc6273ff3401d73014a4834ffe8ae6979f942c07aa" }, // VI03
    .{ .area = 3, .digest = "8ae0cc80490aa35bf9e60796045d571cc11c38fe94a33e54793ee38850a9eb46" }, // VI04
    .{ .area = 4, .digest = "a699a4a113127bec60be335ac5705117b5173fb6e040894049386644ed424985" }, // VI05
    .{ .area = 5, .digest = "d7352f6d331f980e0e98a9a21de8006e710481200415c772f6a9b83e483bdd30" }, // VI06
    .{ .area = 6, .digest = "07c56215c53b2c74115cc32ab2760fd086b8a9fdb514e0aa404fb26d96d633de" }, // VI07
    .{ .area = 7, .digest = "dbb0d56274585aed151a6e31a1cb4905478ca9f0285f06548d3603104c4cc776" }, // VI08
    .{ .area = 8, .digest = "579c083c4e124f3b57a16ed24b90b2bbf359f27c8ea78666830fe7d0cc5616b0" }, // VI09
    .{ .area = 9, .digest = "6da5ce7c64b88c4d78db25940442cbd1fbcec88344fb29cb6a411caf921095b2" }, // VI10
    .{ .area = 10, .digest = "49ee5fd8dc14327113b0868a9d1be234b7ac5240ade3c191ad497c7b447a6cfb" }, // VI11
    .{ .area = 11, .digest = "75f8b9359210630a46b9d275bb2146ee3bd586b4207f19fb5abfdf5ca9903e8f" }, // VI12
    .{ .area = 12, .digest = "5984ca835aefd4c4b655dc1e20e95ee88e25831ebfa63b0d035002d33b08e786" }, // VI13
    .{ .area = 13, .digest = "2e0868b6e3f364621c3f0da6d22a9df76f2dafd0ce38edb83ad8faa3587bdb7a" }, // VI14
    .{ .area = 14, .digest = "df9f04a5994fb47dcb567c8f0fe3300e65985120ed156a56f7af85694e327420" }, // VI15
    // Native region 9.
    .{ .area = 0, .digest = "081fae220771d05e54edcfb1a6aad20d3e957cdfeaeda3b5357566428eeed5f4" }, // VJ01
    .{ .area = 1, .digest = "a7e15a92551b2147d86905454aec8dfb0ceddd3550e325579f028620961af1ec" }, // VJ02
    .{ .area = 2, .digest = "f54663b24214f69e84d30378287315020ad0c2ddd0d8de425e70dd58893aba99" }, // VJ03
    .{ .area = 3, .digest = "585894765ff5854b383681e3a9ab70e6d015df59e06567fe0a7726833880db34" }, // VJ04
    .{ .area = 4, .digest = "7ed87ebfed664e9db9c9de7a4136b04449234e3902b56567503d406baf100477" }, // VJ05
    .{ .area = 5, .digest = "90f10463f6d73553a5979e6104087f9adacead135463d2c30daa87c83982283e" }, // VJ06
    .{ .area = 6, .digest = "991e0d32b4457d890bffecbaa408806983227d7cc2949a1ba5c457897d112a7e" }, // VJ07
    .{ .area = 7, .digest = "5befa4101e310ea8fc09fbf6d65f8f3c56890d06af8a06cd8fc678f0d5ad3e8b" }, // VJ08
    .{ .area = 8, .digest = "4160656b5d82e715b7db48e93d0f9eb9e1998ddca71beb5263bae21d375efb3d" }, // VJ09
    .{ .area = 9, .digest = "8a041c36ce2dea58305d3a0238e7164e736b1e2808d267a17751249a851e4ee9" }, // VJ10
    .{ .area = 10, .digest = "6a2e0e50dad5e9462a6ef297eef9d8ca33a1fda1ab1dcc7458ed57879af4bc73" }, // VJ11
    .{ .area = 11, .digest = "34b8a0d7e3d66cf82cd581960870f6f905d9354e8d18f01394086a3ae5427610" }, // VJ12
    .{ .area = 12, .digest = "32558e881565625d1c2e0d23d3a14d9cd8bd1eeb99fb49449cb7fd679e8d82c3" }, // VJ13
    .{ .area = 13, .digest = "651434267050e9b20ee3b60c0abb38bef900dc67feb1abf0fc057b140c2d8e18" }, // VJ14
    .{ .area = 14, .digest = "1eb8bdb7e3b44a00dc9dad76c57eeacec173e0c75841d82b6f931c0e4aeb337d" }, // VJ15
    .{ .area = 15, .digest = "d5cfa1291e2ca9eb281ddad6a6473fa8b45b475c09f0f6009585171725706dc3" }, // VJ16
    .{ .area = 16, .digest = "fcd26f67b6c42c6762ce5e1c42fa81e5b2865bf61b22ff60099f5bbde146f9a2" }, // VJ17
    .{ .area = 17, .digest = "60b42e88e99fb1ecfaeb430116f6c2dd6f8669b150a04a6cfd9f5252effcd2ae" }, // VJ18
    .{ .area = 18, .digest = "ea8fe6f82e458c60341fadd9ba0a0ffcc5350a94d0a059b64a490a2fe6481629" }, // VJ19
    .{ .area = 19, .digest = "fc2b756cb5f443195c992f47d73e0a22a8cdf9a74342c19fc0ed9d557b9c68d4" }, // VJ20
    .{ .area = 20, .digest = "7a8f2f0bdeea2b165a5a05fca965364eb27377f59b00639aecc0e41300ae152e" }, // VJ21
    .{ .area = 21, .digest = "3529b63c480132365e65e5b542faffd5cbea8b20e1422fd7b8bd96ba1dec34b7" }, // VJ22
    .{ .area = 22, .digest = "41a332a9f53cf8e56b425718f4583b90cd1ff8744adb26bfde9b6ac9dea2db37" }, // VJ23
    .{ .area = 23, .digest = "86b934681a2caee34fd82b27af44f1efe7b984eb452c2a2b055d9a3e260fb054" }, // VJ24
    // Native region 10.
    .{ .area = 0, .digest = "409f430b0500306f5203b68baa9a4df0c86707b21f9f8e07d679358bf0dc5b9b" }, // VK01
    .{ .area = 1, .digest = "ce304b6f798abe5f25a9cc5bb37a81d98913742ee1315a944df818e943c159d4" }, // VK02
    .{ .area = 2, .digest = "5e565f07719e0e2520f3dfdea8d3b01cd7c88b3edb85e550fc73677420a3b79c" }, // VK03
    .{ .area = 3, .digest = "c31bbd30e5f6444dc4981234cd71e2321c4eb08ed88de3c57403e70782a9bc8d" }, // VK04
    .{ .area = 4, .digest = "ff1525aa226ca34b3a455e4d44bc3dd6d41479735c1b640dad3bba774cdb3027" }, // VK05
    .{ .area = 5, .digest = "85fdca8b27675da556a37dc15f0eea86c4e666c42a75844349bc1da877d88651" }, // VK06
    .{ .area = 6, .digest = "ecdab90bbbefaff8d13ba331bbad58f5bf1de54d0c3ca4ba282104fb512bc630" }, // VK07
    .{ .area = 7, .digest = "b5c5b337f7ffb2a1d4d3216941cca135302bab69c6e41493c15ae857985f624d" }, // VK08
    .{ .area = 8, .digest = "16fa9bd1b10b9a57a74eae2bbe7468f417e4f295678275c360c3fcd91f332371" }, // VK09
    .{ .area = 9, .digest = "a4392cd92bddf16435b7095f424f87546401744b4e6ec79168ae222204992add" }, // VK10
    .{ .area = 10, .digest = "565317d37e0ff2e972e0805cf844f0bb4a4006f819f091bb0c71256ee83c5ddf" }, // VK11
    .{ .area = 11, .digest = "e751a63e18b469f71b8cba3930ea313af5440cc9c6992478d7aef17f15d7dd10" }, // VK12
    .{ .area = 12, .digest = "3897bdc57a78412829a71d14acb0b5370d6ea467ed146e68dcce4adbf6953564" }, // VK13
    .{ .area = 13, .digest = "893242dac434e5e89190ee77745d9029822368e2f62c814f2bc7c8149c45778c" }, // VK14
    .{ .area = 14, .digest = "f842669c61fd2b437848cc996ce919c550023a308454a18f47865ea16c7466ee" }, // VK15
    .{ .area = 15, .digest = "ce56480e46f999bb0c09a8397828ce87ba61e4018459c7fda6fff557afa849c1" }, // VK16
    .{ .area = 16, .digest = "aecf4bf627540eda41105536959508176963a2148572b32e16e686a52d9e7686" }, // VK17
    .{ .area = 17, .digest = "46b7b7306cd697d8ba82e616bf03fdb6ef95a924d805f8e78990668652ce642b" }, // VK18
    .{ .area = 18, .digest = "adafa0528515cd65e6ec7a1542c0947b5e9cb629c0311ff9136bfdf135bd4824" }, // VK19
    .{ .area = 19, .digest = "5e631c3d1f2552f14a60d023cea211be6face401d2a8b660a87fef001f74a795" }, // VK20
    .{ .area = 20, .digest = "0d61cc557c82ff27e6b4b403eaa58de121d1284e8b2c9e837a7ce3ee91a7083b" }, // VK21
    .{ .area = 21, .digest = "c15c86163347aac6785b2c586562e0c175b93d77a356965e0582e8e1fc60cd34" }, // VK22
    .{ .area = 22, .digest = "bfc7861fefa40d9a11664afe158b79ad5827da6b955c2219ac3fe73a21a7c355" }, // VK23
    .{ .area = 23, .digest = "229afbf74b3b422cc613fc101e7fdbac901ad978da3e2282af0909d1b06f6175" }, // VK24
    .{ .area = 24, .digest = "e19a8bc0803d9fd57de60235fd6f761a9375c67f5c8df021d21b0a20f82f7632" }, // VK25
    .{ .area = 25, .digest = "2b47b57ce4ae2a67684563299c3688ba871c386c1d90191f0b004a13b4b91153" }, // VK26
    .{ .area = 26, .digest = "f4f710178744ddead270b25da021eb6e8ed553473e2e6b57a5c6b780138e5499" }, // VK27
    .{ .area = 27, .digest = "8af2e1ddf51e3636b7367be977e32eac7a44258ca2f452858f9b9d29fbf360f7" }, // VK28
    .{ .area = 28, .digest = "9b3de5d5e25f3e85141f9f1eac29d8f91937867f49ea081b4dc9e145d7debc0b" }, // VK29
    .{ .area = 29, .digest = "a743f493f9dba65b3e2216d7225197b54703b2a29ea7c6499688aa9dcc7c5e61" }, // VK30
    .{ .area = 30, .digest = "1510af407d29a5033e6c2ba97b52aae2a681385f4b469d1ab1dcb7fe83b09763" }, // VK31
    .{ .area = 31, .digest = "030a826fa95003d20dfcecd71759bf5a25d1ed0ddbbbca9844d80d68b878d5a1" }, // VK32
    .{ .area = 32, .digest = "c5c65cfa4b1d0b02e352e172d416f7c705246d8b7b2b1f1fb1d4b1d24d72f58a" }, // VK33
    .{ .area = 33, .digest = "81e3a0c262796d819220f7b1c9f1adcbd8895ca9d569b0eece00bf59a5f72823" }, // VK34
    .{ .area = 34, .digest = "652b3894e659ee5aec74facc6247893b96a9142598823b557ba6b287d2cb1b7a" }, // VK35
    .{ .area = 35, .digest = "a817a4149b9d97a6c84ec183ab086ba6922055285c6055390cadfb08c08036c1" }, // VK36
    .{ .area = 36, .digest = "d615d236f0ed434f16bf4ec522b4a877dac6589e213b2f77f864dbdb27bfb835" }, // VK37
    // Native region 12.
    .{ .area = 0, .digest = "f01ced4efd766fbc6ddab59e396bd4c55774ac313b1c82e107bfe8efbcef3a24" }, // WA
    .{ .area = 1, .digest = "b5d8d442804c65787d23c34b4f434d3b9ece3cbaa23a480909143927e4327f16" }, // WB
    .{ .area = 2, .digest = "a439f7b26356eb0867ff66001886bc673fc7d4f907dd1940ef1a84a8f54b72dc" }, // WC
    .{ .area = 3, .digest = "a782fdc9ddb327be260ebc116d726c3c2c8bbac925e35361d6f99de1835ee559" }, // WD
    .{ .area = 4, .digest = "2c76f1eb9d9017aeaad5d14c25897aad2919507a814e9be7701e739c03240195" }, // WE
    .{ .area = 5, .digest = "d8c2a86180976b770164673156f4e510c5a50e38c1ab5855863b8eb2e60d1072" }, // WF
    .{ .area = 6, .digest = "ae02d75617a8d0cd2956df10d7ff18a09b6472b56d9075bcbfb3ab9d8066f28d" }, // WG
    .{ .area = 7, .digest = "63dec6fe22f7e54a2118ccdbf122790a64b25cc60de8aaab2fcc3ec9e050f786" }, // WH
    .{ .area = 8, .digest = "b116872b1f8f34ae0bea66b1b23b6e912891546224ce5344576e2d1ca537904c" }, // WI
    .{ .area = 9, .digest = "2e887b6e8f83323c244c803131457288ebbc98b47ff11612373f390d15d20b7d" }, // WJ
    .{ .area = 10, .digest = "def3045d53a3829c24099fbaf4145d46f964c57357c66509801dac82b2f8ac7b" }, // WK
};

test "native field and world lookup never aliases missing or other physical regions" {
    const first = [_]u8{ 0x3a, 0x42, 0x2a, 0x59, 0xf5, 0x01, 0x7f, 0x5f, 0xfc, 0xd6, 0x15, 0x80, 0xae, 0xb1, 0x29, 0x9f, 0xc6, 0x2b, 0xe3, 0x69, 0xb2, 0x46, 0x82, 0x5a, 0x2a, 0xd4, 0x09, 0xb8, 0x58, 0x15, 0xbc, 0xb6 };
    try std.testing.expect(matches(0, 0, first));
    try std.testing.expect(!matches(0, 1, first));
    try std.testing.expect(!matches(11, 0, first));
    try std.testing.expect(!matches(12, 0, first));
    try std.testing.expect(!matches(12, 11, first));
}
