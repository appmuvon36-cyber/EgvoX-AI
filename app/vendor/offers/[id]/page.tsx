import { OfferDetailView } from '@/apps/web/workspace/RecruitmentViews';
export default async function VendorOfferPage({params}:{params:Promise<{id:string}>}){const {id}=await params;return <OfferDetailView offerId={id}/>;}
