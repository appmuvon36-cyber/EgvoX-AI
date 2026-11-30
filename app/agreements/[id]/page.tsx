import { AgreementView } from '@/apps/web/workspace/RecruitmentViews';
export default async function AgreementPage({params}:{params:Promise<{id:string}>}){const {id}=await params;return <AgreementView agreementId={id}/>;}
