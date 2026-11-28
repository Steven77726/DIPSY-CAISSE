import {defineConfig} from '@playwright/test';
export default defineConfig({
 testDir:'./e2e',timeout:60000,expect:{timeout:15000},fullyParallel:false,workers:1,
 reporter:[['list'],['html',{open:'never'}]],
 use:{baseURL:'http://127.0.0.1:5282',trace:'retain-on-failure',screenshot:'only-on-failure',acceptDownloads:true},
 projects:[{name:'chromium',use:{browserName:'chromium'}},{name:'webkit',use:{browserName:'webkit'}}],
 webServer:{command:'node scripts/qa-server.mjs',url:'http://127.0.0.1:5282',timeout:120000,reuseExistingServer:!process.env.CI},
});
