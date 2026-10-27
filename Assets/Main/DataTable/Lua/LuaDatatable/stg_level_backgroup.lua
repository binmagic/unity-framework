local et = {} 
local data_table = 
 {
 ["index"] = {
["id"] = {1,"number"},
["layerId"] = {2,"string"},
["layerName"] = {3,"string"},
["layerType"] = {4,"string"},
["orderInLayer"] = {5,"string"},
["speedCoefficient"] = {6,"string"},
["useTileLoop"] = {7,"string"},
["tileSpritePaths"] = {8,"string"},
["enableScatterSpawn"] = {9,"string"},
["scatterInterval"] = {10,"string"},
["scatterMaxActive"] = {11,"string"},
["scatterOverlapCheckRadius"] = {12,"string"},
["scatterSpawnYOffset"] = {13,"string"},
["scatterRules"] = {14,"string"},
},
["data"] = { 
	[6]={6,"layer_ba01f128","新视差层","parallax","0","1","1","Assets/GUI/1.png|Assets/GUI/2.png|Assets/GUI/3.png","0","1|2","6","150","100",""},
	[7]={7,"layer_3c3d6416","新随机散布层","parallax","10","1","0","","1","1|2","6","150","100","新规则|Assets/Main/Sprites/ItemIcons/Common_icon_oil.png|1|1|1|1"},
	[8]={8,"layer_914eb45c","新随机散布层","parallax","10","0.5","0","","1","1|2","6","150","100","新规则|Assets/GUI/Sprites/Icons/Colored/Media/Camera - Eye.png|1|2|1|1"},
	[9]={9,"layer_772c9911","test","parallax","0","1","0","","0","1|2","6","150","100",""},
	[10]={10,"1","0","parallax","0","0.2","1","Assets/Main/Sprites/Backgroup/dust01.png","0","100|2","100","100","100",""},
	[11]={11,"10","10","parallax","0","0","0","","1","100|2","100","100","100","新规则|Assets/Main/Sprites/ItemIcons/Common_icon_oil.png|1|1|1|1"},
	[12]={12,"layer_play","unit","unit","100","0","0","","0","1|2","6","150","100",""},
},

}
return data_table